import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../config/app_config.dart';
import '../models/transfer_models.dart';
import '../network/flashbeam_client.dart';
import '../transfer/byte_counting_transformer.dart';

class _QueuedJob {
  _QueuedJob({
    required this.task,
    required this.runner,
  });

  TransferTask task;
  final Future<TransferTask> Function(
    CancellationToken token,
    void Function(TransferTask) onProgress,
  ) runner;
}

/// Manages concurrent transfer batching (default 3 streams) while giving
/// files larger than 100 MB an exclusive full-bandwidth execution slot.
class TransferQueueManager {
  TransferQueueManager({
    required this.client,
    int maxConcurrency = AppConfig.defaultConcurrency,
    this.maxAutoRetries = 4,
    this.retryBackoff = const [
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 12),
    ],
  }) : _maxConcurrency = maxConcurrency.clamp(1, 6);

  final FlashBeamClient client;
  final int maxAutoRetries;
  final List<Duration> retryBackoff;
  int _maxConcurrency;

  final Map<String, TransferTask> _tasks = {};
  final Queue<String> _pendingQueue = Queue<String>();
  final Map<String, _QueuedJob> _jobs = {};
  final Map<String, CancellationToken> _activeTokens = {};
  final Set<String> _activeIds = {};
  final Map<String, int> _retryCounts = {};
  final Set<String> _autoPausedIds = {};
  final List<Timer> _retryTimers = [];
  bool _runningLargeExclusive = false;

  final StreamController<List<TransferTask>> _updatesController =
      StreamController<List<TransferTask>>.broadcast();

  Stream<List<TransferTask>> get tasksStream => _updatesController.stream;
  List<TransferTask> get tasks => List.unmodifiable(_tasks.values);
  int get maxConcurrency => _maxConcurrency;
  int get activeCount => _activeIds.length;

  void setMaxConcurrency(int value) {
    _maxConcurrency = value.clamp(1, 6);
    _pumpQueue();
  }

  String enqueueUpload({
    required String host,
    required int port,
    required File file,
    required int fileSize,
    required String fileName,
    required String deviceName,
    String relativePath = '',
    String? token,
    String? peerDeviceName,
    bool verifySha256 = false,
    bool useTls = false,
    String? tlsFingerprint,
  }) {
    final transferId = const Uuid().v4();
    final initialTask = TransferTask(
      transferId: transferId,
      fileName: fileName,
      relativePath: relativePath,
      localPath: file.path,
      totalBytes: fileSize,
      direction: TransferDirection.upload,
      status: TransferStatus.queued,
      peerDeviceName: peerDeviceName ?? host,
    );

    _jobs[transferId] = _QueuedJob(
      task: initialTask,
      runner: (cancelToken, onProgress) => client.uploadFile(
        host: host,
        port: port,
        file: file,
        transferId: transferId,
        deviceName: deviceName,
        relativePath: relativePath,
        token: token,
        peerDeviceName: peerDeviceName,
        verifySha256: verifySha256,
        useTls: useTls,
        tlsFingerprint: tlsFingerprint,
        cancellationToken: cancelToken,
        onProgress: onProgress,
      ),
    );
    _tasks[transferId] = initialTask;
    _pendingQueue.add(transferId);
    _emitSnapshot();
    _pumpQueue();
    return transferId;
  }

  String enqueueDownload({
    required String host,
    required int port,
    required String fileId,
    required String fileName,
    required String saveDirectory,
    required int fileSize,
    String relativePath = '',
    String? token,
    String? peerDeviceName,
    bool useTls = false,
    String? tlsFingerprint,
  }) {
    final transferId = 'dl_$fileId';
    final initialTask = TransferTask(
      transferId: transferId,
      fileName: fileName,
      relativePath: relativePath,
      localPath: saveDirectory,
      remoteFileId: fileId,
      totalBytes: fileSize,
      direction: TransferDirection.download,
      status: TransferStatus.queued,
      peerDeviceName: peerDeviceName ?? host,
    );

    _jobs[transferId] = _QueuedJob(
      task: initialTask,
      runner: (cancelToken, onProgress) => client.downloadFile(
        host: host,
        port: port,
        fileId: fileId,
        fileName: fileName,
        saveDirectory: saveDirectory,
        totalBytes: fileSize,
        relativePath: relativePath,
        token: token,
        peerDeviceName: peerDeviceName,
        transferId: transferId,
        useTls: useTls,
        tlsFingerprint: tlsFingerprint,
        cancellationToken: cancelToken,
        onProgress: onProgress,
      ),
    );
    _tasks[transferId] = initialTask;
    _pendingQueue.add(transferId);
    _emitSnapshot();
    _pumpQueue();
    return transferId;
  }

  void pauseTask(String transferId) {
    _autoPausedIds.remove(transferId);
    final token = _activeTokens[transferId];
    if (token != null) {
      token.pause();
      return;
    }
    if (_pendingQueue.contains(transferId)) {
      _pendingQueue.remove(transferId);
      final current = _tasks[transferId];
      if (current != null) {
        _tasks[transferId] = current.copyWith(status: TransferStatus.paused);
        _emitSnapshot();
      }
    }
  }

  void resumeTask(String transferId) {
    _autoPausedIds.remove(transferId);
    _retryCounts[transferId] = 0;
    final current = _tasks[transferId];
    final job = _jobs[transferId];
    if (current == null || job == null) return;
    if (current.status != TransferStatus.paused &&
        current.status != TransferStatus.failed) {
      return;
    }
    _tasks[transferId] = current.copyWith(
      status: TransferStatus.queued,
      clearError: true,
    );
    if (!_pendingQueue.contains(transferId)) {
      _pendingQueue.addFirst(transferId);
    }
    _emitSnapshot();
    _pumpQueue();
  }

  /// Immediately resumes any tasks interrupted by a transient network drop.
  void resumeAllAutoPaused() {
    for (final id in _autoPausedIds.toList()) {
      resumeTask(id);
    }
  }

  void cancelTask(String transferId) {
    _autoPausedIds.remove(transferId);
    final token = _activeTokens[transferId];
    if (token != null) {
      token.cancel();
      return;
    }
    _pendingQueue.remove(transferId);
    final current = _tasks[transferId];
    if (current != null && !current.status.isTerminal) {
      _tasks[transferId] = current.copyWith(status: TransferStatus.cancelled);
      _emitSnapshot();
    }
  }

  void clearCompleted() {
    _tasks.removeWhere((_, task) => task.status.isTerminal);
    _emitSnapshot();
  }

  void _pumpQueue() {
    if (_runningLargeExclusive) return;

    while (_pendingQueue.isNotEmpty) {
      final nextId = _pendingQueue.first;
      final job = _jobs[nextId];
      if (job == null) {
        _pendingQueue.removeFirst();
        continue;
      }

      final isLarge = job.task.totalBytes > AppConfig.largeFileThresholdBytes;
      if (isLarge) {
        // Large files wait for existing transfers to drain, then take exclusive bandwidth.
        if (_activeIds.isNotEmpty) return;
        _runningLargeExclusive = true;
        _pendingQueue.removeFirst();
        _startJob(nextId, job, wasLargeExclusive: true);
        return;
      }

      if (_activeIds.length >= _maxConcurrency) {
        return;
      }
      _pendingQueue.removeFirst();
      _startJob(nextId, job, wasLargeExclusive: false);
    }
  }

  void _startJob(
    String transferId,
    _QueuedJob job, {
    required bool wasLargeExclusive,
  }) {
    final token = CancellationToken();
    _activeIds.add(transferId);
    _activeTokens[transferId] = token;

    job
        .runner(token, (updatedTask) {
          _tasks[transferId] = updatedTask;
          _emitSnapshot();
        })
        .then((finalTask) {
          _tasks[transferId] = finalTask;
          if (finalTask.status == TransferStatus.completed) {
            _retryCounts.remove(transferId);
            _autoPausedIds.remove(transferId);
          }
        })
        .catchError((Object err) {
          final current = _tasks[transferId] ?? job.task;
          final attempts = _retryCounts[transferId] ?? 0;
          if (!token.isAborted && attempts < maxAutoRetries) {
            final nextAttempt = attempts + 1;
            _retryCounts[transferId] = nextAttempt;
            _autoPausedIds.add(transferId);
            final delay = retryBackoff[
                (nextAttempt - 1).clamp(0, retryBackoff.length - 1)];
            _tasks[transferId] = current.copyWith(
              status: TransferStatus.paused,
              errorMessage:
                  'Network interrupted — auto-resuming ($nextAttempt/$maxAutoRetries)...',
            );
            late final Timer timer;
            timer = Timer(delay, () {
              _retryTimers.remove(timer);
              if (_autoPausedIds.remove(transferId)) {
                final latest = _tasks[transferId];
                if (latest != null && latest.status == TransferStatus.paused) {
                  _tasks[transferId] = latest.copyWith(
                    status: TransferStatus.queued,
                    clearError: true,
                  );
                  if (!_pendingQueue.contains(transferId)) {
                    _pendingQueue.addFirst(transferId);
                  }
                  _emitSnapshot();
                  _pumpQueue();
                }
              }
            });
            _retryTimers.add(timer);
          } else {
            _autoPausedIds.remove(transferId);
            _tasks[transferId] = current.copyWith(
              status: TransferStatus.failed,
              errorMessage: err.toString(),
            );
          }
        })
        .whenComplete(() {
          _activeIds.remove(transferId);
          _activeTokens.remove(transferId);
          if (wasLargeExclusive) {
            _runningLargeExclusive = false;
          }
          _emitSnapshot();
          _pumpQueue();
        });
  }

  void _emitSnapshot() {
    if (!_updatesController.isClosed) {
      _updatesController.add(List.unmodifiable(_tasks.values));
    }
  }

  Future<void> dispose() async {
    for (final timer in _retryTimers) {
      timer.cancel();
    }
    _retryTimers.clear();
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    await _updatesController.close();
  }
}
