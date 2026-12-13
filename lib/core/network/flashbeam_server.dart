import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../config/app_config.dart';
import '../models/device_info.dart';
import '../models/transfer_models.dart';
import '../transfer/byte_counting_transformer.dart';
import '../transfer/isolate_workers.dart';
import '../transfer/path_sanitizer.dart';
import '../transfer/speed_meter.dart';
import 'web_share_page.dart';

/// Auth callback validating an incoming session token.
typedef TokenValidator = bool Function(String? token);

/// Pairing handler callback returning `{token, deviceId, deviceName}` or `null` if rejected.
typedef PairRequestHandler = Future<Map<String, dynamic>?> Function(
  Map<String, dynamic> body,
);

/// Callback resolving a downloadable file by ID for PC -> Mobile pull.
typedef DownloadLookup = File? Function(String fileId);

/// Callback handling WebSocket upgrade requests.
typedef WsUpgradeHandler = Future<void> Function(HttpRequest request);

/// Callback returning queued PC -> Mobile file offers for Browser Guest downloads.
typedef OffersListProvider = List<Map<String, dynamic>> Function();

/// Callback invoked when a Browser Guest posts clipboard text via HTTP.
typedef HttpClipboardHandler = void Function(String text, String senderName);

/// Pure `dart:io` high-throughput HTTP server anchored on Windows PC.
/// Streams raw binary bodies directly into `.part` files via `IOSink.addStream`
/// without buffering entire files in RAM.
class FlashBeamServer {
  FlashBeamServer({
    required this.deviceId,
    required this.deviceName,
    required this.saveDirectory,
    this.port = AppConfig.defaultHttpPort,
    this.verifySha256 = false,
    this.webShareEnabled = true,
    this.useTls = false,
    this.securityContext,
    this.tlsFingerprint,
    this.tokenValidator,
    this.pairHandler,
    this.downloadLookup,
    this.wsUpgradeHandler,
    this.offersListProvider,
    this.onHttpClipboardReceived,
  });

  final String deviceId;
  String deviceName;
  final int port;
  bool verifySha256;
  bool webShareEnabled;
  bool useTls;
  SecurityContext? securityContext;
  String? tlsFingerprint;
  String saveDirectory;

  TokenValidator? tokenValidator;
  PairRequestHandler? pairHandler;
  DownloadLookup? downloadLookup;
  WsUpgradeHandler? wsUpgradeHandler;
  OffersListProvider? offersListProvider;
  HttpClipboardHandler? onHttpClipboardReceived;

  HttpServer? _server;
  bool _isPaused = false;
  final StreamController<TransferTask> _taskEvents =
      StreamController<TransferTask>.broadcast();
  final Map<String, CancellationToken> _activeTokens = {};

  Stream<TransferTask> get taskUpdates => _taskEvents.stream;
  bool get isRunning => _server != null;
  bool get isPaused => _isPaused;
  int get boundPort => _server?.port ?? port;

  void updateSaveDirectory(String dir) {
    saveDirectory = dir;
  }

  void pauseAccepting() {
    _isPaused = true;
  }

  void resumeAccepting() {
    _isPaused = false;
  }

  Future<int> start() async {
    if (_server != null) return _server!.port;
    final HttpServer server;
    if (useTls && securityContext != null) {
      server = await HttpServer.bindSecure(
        InternetAddress.anyIPv4,
        port,
        securityContext!,
        shared: true,
      );
    } else {
      server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
    }
    _server = server;
    server.idleTimeout = const Duration(seconds: 30);
    server.listen(
      _handleRequest,
      onError: (_) {},
      cancelOnError: false,
    );
    return server.port;
  }

  Future<void> stop() async {
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    final srv = _server;
    _server = null;
    if (srv != null) {
      await srv.close(force: true);
    }
  }

  Future<void> dispose() async {
    await stop();
    await _taskEvents.close();
  }

  void cancelTransfer(String transferId) {
    _activeTokens[transferId]?.cancel();
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      final method = request.method.toUpperCase();

      if (method == 'GET' && (path == '/' || path == '/web')) {
        if (!webShareEnabled) {
          await _writeJson(request.response, HttpStatus.notFound, {
            'error': 'Browser Web Share is disabled in Settings.',
          });
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.html;
        request.response.write(buildWebShareHtml(deviceName));
        await request.response.close();
        return;
      }

      if (method == 'GET' && path == '/api/v1/ping') {
        await _writeJson(request.response, HttpStatus.ok, {
          'app': AppConfig.appName,
          'version': AppConfig.appVersion,
          'deviceId': deviceId,
          'deviceName': deviceName,
          'platform': Platform.operatingSystem,
          'tls': useTls,
          if (tlsFingerprint != null) 'tlsFingerprint': tlsFingerprint,
        });
        return;
      }

      if (_isPaused) {
        await _writeJson(request.response, HttpStatus.serviceUnavailable, {
          'error': 'Server is paused.',
        });
        return;
      }

      if (method == 'POST' && path == '/api/v1/pair') {
        await _handlePair(request);
        return;
      }

      if (!_isAuthorized(request)) {
        await _writeJson(request.response, HttpStatus.unauthorized, {
          'error': 'Unauthorized or invalid session token.',
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/ws') {
        final handler = wsUpgradeHandler;
        if (handler == null) {
          await _writeJson(request.response, HttpStatus.notImplemented, {
            'error': 'WebSocket hub not configured.',
          });
          return;
        }
        await handler(request);
        return;
      }

      if (method == 'GET' && path == '/api/v1/upload/status') {
        await _handleUploadStatus(request);
        return;
      }

      if (method == 'POST' && path == '/api/v1/upload') {
        await _handleUpload(request);
        return;
      }

      if (method == 'GET' && path == '/api/v1/offers') {
        final files = offersListProvider?.call() ?? const <Map<String, dynamic>>[];
        await _writeJson(request.response, HttpStatus.ok, {'files': files});
        return;
      }

      if (method == 'POST' && path == '/api/v1/clipboard') {
        final rawBody = await utf8.decoder.bind(request).join();
        final decoded = jsonDecode(rawBody);
        if (decoded is Map<String, dynamic>) {
          final text = (decoded['text'] ?? '').toString().trim();
          final sender =
              (decoded['sourceDeviceName'] ?? 'Browser Guest').toString();
          if (text.isNotEmpty) {
            onHttpClipboardReceived?.call(text, sender);
          }
        }
        await _writeJson(request.response, HttpStatus.ok, {'ok': true});
        return;
      }

      if (method == 'GET' && path.startsWith('/api/v1/download/')) {
        final fileId = path.substring('/api/v1/download/'.length);
        await _handleDownload(request, fileId);
        return;
      }

      await _writeJson(request.response, HttpStatus.notFound, {
        'error': 'Endpoint not found.',
      });
    } catch (e) {
      try {
        await _writeJson(request.response, HttpStatus.internalServerError, {
          'error': e.toString(),
        });
      } catch (_) {}
    }
  }

  bool _isAuthorized(HttpRequest request) {
    final validator = tokenValidator;
    if (validator == null) return true;
    final token = request.headers.value('X-Session-Token') ??
        request.uri.queryParameters['token'];
    return validator(token);
  }

  Future<void> _handlePair(HttpRequest request) async {
    final handler = pairHandler;
    if (handler == null) {
      await _writeJson(request.response, HttpStatus.ok, {
        'token': 'open-dev-token',
        'deviceId': deviceId,
        'deviceName': deviceName,
      });
      return;
    }

    final rawBody = await utf8.decoder.bind(request).join();
    final Map<String, dynamic> payload;
    try {
      payload = jsonDecode(rawBody) as Map<String, dynamic>;
    } catch (_) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': 'Invalid JSON pairing request.',
      });
      return;
    }

    final result = await handler(payload);
    if (result == null) {
      await _writeJson(request.response, HttpStatus.forbidden, {
        'error': 'Pairing rejected or invalid PIN.',
      });
      return;
    }
    await _writeJson(request.response, HttpStatus.ok, result);
  }

  Future<void> _handleUploadStatus(HttpRequest request) async {
    final transferId =
        request.uri.queryParameters['transferId']?.trim() ?? '';
    if (transferId.isEmpty) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': 'Missing transferId query parameter.',
      });
      return;
    }
    final partFile = _partFileFor(transferId);
    final received = await partFile.exists() ? await partFile.length() : 0;
    await _writeJson(request.response, HttpStatus.ok, {
      'transferId': transferId,
      'receivedBytes': received,
    });
  }

  Future<void> _handleUpload(HttpRequest request) async {
    final transferId = PathSanitizer.sanitizeFileName(
      request.headers.value('X-Transfer-Id') ??
          'tx_${DateTime.now().microsecondsSinceEpoch}',
    );
    final rawFileName = request.headers.value('X-File-Name') ?? 'unnamed.bin';
    final rawRelative = request.headers.value('X-Relative-Path') ?? '';
    final fileName = PathSanitizer.sanitizeFileName(rawFileName);
    final totalSize =
        int.tryParse(request.headers.value('X-File-Size') ?? '0') ?? 0;
    final offset = int.tryParse(request.headers.value('X-Offset') ?? '0') ?? 0;
    final expectedSha256 = request.headers.value('X-Sha256')?.trim();
    final peerName = PathSanitizer.decodeHeaderValue(
      request.headers.value('X-Device-Name') ?? 'Mobile Device',
    );

    late final File targetFile;
    try {
      targetFile = PathSanitizer.resolveDestinationFile(
        baseDirectory: saveDirectory,
        fileName: fileName,
        relativeDir: rawRelative,
      );
    } on ArgumentError catch (e) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': e.message.toString(),
      });
      return;
    }

    final partFile = _partFileFor(transferId);
    await partFile.parent.create(recursive: true);

    if (offset > 0) {
      final existingLen = await partFile.exists() ? await partFile.length() : 0;
      if (existingLen < offset) {
        await _writeJson(request.response, HttpStatus.conflict, {
          'error': 'Resume offset exceeds existing .part length.',
          'receivedBytes': existingLen,
        });
        return;
      }
      if (existingLen > offset) {
        final raf = await partFile.open(mode: FileMode.writeOnlyAppend);
        await raf.truncate(offset);
        await raf.close();
      }
    }

    final token = CancellationToken();
    _activeTokens[transferId] = token;
    final meter = SpeedMeter(totalBytes: totalSize, initialBytes: offset);
    final startedAt = DateTime.now();

    var task = TransferTask(
      transferId: transferId,
      fileName: fileName,
      relativePath: PathSanitizer.sanitizeRelativeDir(rawRelative),
      localPath: targetFile.path,
      totalBytes: totalSize,
      transferredBytes: offset,
      direction: TransferDirection.download,
      status: TransferStatus.transferring,
      peerDeviceName: peerName,
      startedAt: startedAt,
    );
    _emitTask(task);

    IOSink? sink;
    var receivedThisRequest = 0;
    try {
      sink = partFile.openWrite(
        mode: offset > 0 ? FileMode.writeOnlyAppend : FileMode.writeOnly,
      );

      await sink.addStream(
        request.transform(
          ByteCountingTransformer(
            cancellationToken: token,
            onBytes: (chunkLen) {
              receivedThisRequest += chunkLen;
              meter.addBytes(chunkLen);
              if (meter.shouldEmit()) {
                _emitTask(
                  task.copyWith(
                    transferredBytes: meter.transferredBytes,
                    currentSpeedBps: meter.currentSpeedBps,
                    averageSpeedBps: meter.averageSpeedBps,
                    etaSeconds: meter.etaSeconds,
                    showFiveGhzHint: meter.shouldShowFiveGhzHint,
                  ),
                );
              }
            },
          ),
        ),
      );
      await sink.flush();
      await sink.close();
      sink = null;

      final finalLen = await partFile.length();
      if (totalSize > 0 && finalLen != totalSize) {
        // Incomplete stream (client disconnected mid-transfer). Keep .part for resume!
        _emitTask(
          task.copyWith(
            transferredBytes: finalLen,
            status: TransferStatus.paused,
            errorMessage: 'Connection interrupted at $finalLen / $totalSize bytes.',
          ),
        );
        await _writeJson(request.response, HttpStatus.badRequest, {
          'error': 'Incomplete upload.',
          'receivedBytes': finalLen,
        });
        return;
      }

      if ((verifySha256 || (expectedSha256 != null && expectedSha256.isNotEmpty)) &&
          expectedSha256 != null &&
          expectedSha256.isNotEmpty) {
        _emitTask(
          task.copyWith(
            transferredBytes: finalLen,
            status: TransferStatus.verifying,
          ),
        );
        final actualHash = await computeFileSha256InIsolate(partFile.path);
        if (actualHash.toLowerCase() != expectedSha256.toLowerCase()) {
          await partFile.delete();
          _emitTask(
            task.copyWith(
              status: TransferStatus.failed,
              errorMessage: 'SHA-256 verification failed.',
            ),
          );
          await _writeJson(request.response, HttpStatus.unprocessableEntity, {
            'error': 'SHA-256 checksum mismatch.',
          });
          return;
        }
      }

      await targetFile.parent.create(recursive: true);
      final uniqueDest = await PathSanitizer.ensureUniqueFile(targetFile);
      await _moveFile(partFile, uniqueDest);

      final completedTask = task.copyWith(
        localPath: uniqueDest.path,
        fileName: p.basename(uniqueDest.path),
        transferredBytes: finalLen,
        currentSpeedBps: meter.averageSpeedBps,
        averageSpeedBps: meter.averageSpeedBps,
        etaSeconds: 0,
        status: TransferStatus.completed,
        completedAt: DateTime.now(),
      );
      _emitTask(completedTask);

      await _writeJson(request.response, HttpStatus.ok, {
        'transferId': transferId,
        'savedPath': uniqueDest.path,
        'receivedBytes': finalLen,
        'sessionBytes': receivedThisRequest,
      });
    } on TransferAbortedException catch (e) {
      await _safeCloseSink(sink);
      final currentLen = await partFile.exists() ? await partFile.length() : 0;
      _emitTask(
        task.copyWith(
          transferredBytes: currentLen,
          status: e.paused ? TransferStatus.paused : TransferStatus.cancelled,
        ),
      );
      if (!e.paused && await partFile.exists()) {
        await partFile.delete();
      }
      await _writeJson(request.response, 499, {'error': e.toString()});
    } catch (e) {
      await _safeCloseSink(sink);
      final currentLen = await partFile.exists() ? await partFile.length() : 0;
      _emitTask(
        task.copyWith(
          transferredBytes: currentLen,
          status: TransferStatus.paused,
          errorMessage: e.toString(),
        ),
      );
      rethrow;
    } finally {
      _activeTokens.remove(transferId);
    }
  }

  Future<void> _handleDownload(HttpRequest request, String fileId) async {
    final lookup = downloadLookup;
    final file = lookup?.call(Uri.decodeComponent(fileId));
    if (file == null || !await file.exists()) {
      await _writeJson(request.response, HttpStatus.notFound, {
        'error': 'File offer not found.',
      });
      return;
    }

    final totalSize = await file.length();
    var start = 0;
    var end = totalSize > 0 ? totalSize - 1 : 0;
    var isRange = false;

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring('bytes='.length).split(',').first.trim();
      final parts = spec.split('-');
      final parsedStart = int.tryParse(parts[0]);
      final parsedEnd = parts.length > 1 && parts[1].isNotEmpty
          ? int.tryParse(parts[1])
          : null;

      if (parsedStart == null ||
          parsedStart < 0 ||
          (totalSize > 0 && parsedStart >= totalSize)) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes */$totalSize',
        );
        await request.response.close();
        return;
      }
      start = parsedStart;
      if (parsedEnd != null && parsedEnd < totalSize) {
        end = parsedEnd;
      }
      isRange = true;
    }

    final contentLength = totalSize == 0 ? 0 : (end - start + 1);
    final response = request.response;
    response.bufferOutput = false;
    response.statusCode =
        isRange ? HttpStatus.partialContent : HttpStatus.ok;
    response.headers.contentType = ContentType.binary;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.contentLength = contentLength;
    if (isRange) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$totalSize',
      );
    }

    if (totalSize == 0) {
      await response.close();
      return;
    }

    final meter = SpeedMeter(totalBytes: totalSize, initialBytes: start);
    final transferId = 'dl_${Uri.decodeComponent(fileId)}';
    final fileName = p.basename(file.path);
    var task = TransferTask(
      transferId: transferId,
      fileName: fileName,
      localPath: file.path,
      remoteFileId: fileId,
      totalBytes: totalSize,
      transferredBytes: start,
      direction: TransferDirection.upload,
      status: TransferStatus.transferring,
      startedAt: DateTime.now(),
    );
    _emitTask(task);

    try {
      await response.addStream(
        file.openRead(start, end + 1).transform(
          ByteCountingTransformer(
            onBytes: (chunkLen) {
              meter.addBytes(chunkLen);
              if (meter.shouldEmit()) {
                _emitTask(
                  task.copyWith(
                    transferredBytes: meter.transferredBytes,
                    currentSpeedBps: meter.currentSpeedBps,
                    averageSpeedBps: meter.averageSpeedBps,
                    etaSeconds: meter.etaSeconds,
                    showFiveGhzHint: meter.shouldShowFiveGhzHint,
                  ),
                );
              }
            },
          ),
        ),
      );
      await response.close();
      _emitTask(
        task.copyWith(
          transferredBytes: end + 1,
          currentSpeedBps: meter.averageSpeedBps,
          averageSpeedBps: meter.averageSpeedBps,
          etaSeconds: 0,
          status: TransferStatus.completed,
          completedAt: DateTime.now(),
        ),
      );
    } catch (e) {
      _emitTask(
        task.copyWith(
          transferredBytes: meter.transferredBytes,
          status: TransferStatus.paused,
          errorMessage: e.toString(),
        ),
      );
    }
  }

  File _partFileFor(String transferId) {
    final safeId = PathSanitizer.sanitizeFileName(transferId);
    return File(p.join(saveDirectory, '.flashbeam_tmp', '$safeId.part'));
  }

  Future<void> _moveFile(File source, File destination) async {
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      // Cross-volume fallback: stream copy then delete .part.
      final sink = destination.openWrite();
      await sink.addStream(source.openRead());
      await sink.flush();
      await sink.close();
      if (await source.exists()) {
        await source.delete();
      }
    }
  }

  Future<void> _safeCloseSink(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.flush();
      await sink.close();
    } catch (_) {}
  }

  void _emitTask(TransferTask task) {
    if (!_taskEvents.isClosed) {
      _taskEvents.add(task);
    }
  }

  Future<void> _writeJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }

  DeviceInfo toDeviceInfo(String ip) => DeviceInfo(
        deviceId: deviceId,
        deviceName: deviceName,
        platform: Platform.operatingSystem,
        ip: ip,
        port: boundPort,
        version: AppConfig.appVersion,
      );
}
