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
  }) : _maxConcurrency = maxConcurrency.clamp(1, 6);

  final FlashBeamClient client;
  int _maxConcurrency;

  final Map<String, TransferTask> _tasks = {};
  final Queue<String> _pendingQueue = Queue<String>();
  final Map<String, _QueuedJob> _jobs = {};
  final Map<String, CancellationToken> _activeTokens = {};
  final Set<String> _activeIds = {};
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

  void cancelTask(String transferId) {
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
        })
        .catchError((Object err) {
          final current = _tasks[transferId] ?? job.task;
          _tasks[transferId] = current.copyWith(
            status: TransferStatus.failed,
            errorMessage: err.toString(),
          );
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
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    await _updatesController.close();
  }
}
