import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/device_info.dart';
import '../models/transfer_models.dart';
import '../transfer/byte_counting_transformer.dart';
import '../transfer/isolate_workers.dart';
import '../transfer/path_sanitizer.dart';
import '../transfer/speed_meter.dart';
import 'tls_certificate_service.dart';

typedef ProgressCallback = void Function(TransferTask task);

/// Pure `dart:io` streaming HTTP/HTTPS client optimized for maximum LAN hotspot throughput.
class FlashBeamClient {
  FlashBeamClient({this.maxConnectionsPerHost = 6}) {
    _plainClient = _newHttpClient(expectedFingerprint: null);
  }

  final int maxConnectionsPerHost;
  late final HttpClient _plainClient;
  final Map<String, HttpClient> _pinnedClients = {};

  HttpClient _newHttpClient({required String? expectedFingerprint}) {
    return TlsCertificateService.createPinnedHttpClient(
      expectedFingerprint: expectedFingerprint,
      maxConnectionsPerHost: maxConnectionsPerHost,
    );
  }

  HttpClient _clientFor({required bool useTls, String? expectedFingerprint}) {
    if (!useTls || expectedFingerprint == null || expectedFingerprint.isEmpty) {
      return _plainClient;
    }
    return _pinnedClients.putIfAbsent(
      expectedFingerprint,
      () => _newHttpClient(expectedFingerprint: expectedFingerprint),
    );
  }

  Uri _buildUri(
    String host,
    int port,
    String path, {
    required bool useTls,
    Map<String, String>? queryParameters,
  }) {
    return useTls
        ? Uri.https('$host:$port', path, queryParameters)
        : Uri.http('$host:$port', path, queryParameters);
  }

  void close({bool force = false}) {
    _plainClient.close(force: force);
    for (final c in _pinnedClients.values) {
      c.close(force: force);
    }
    _pinnedClients.clear();
  }

  /// Fast health check probe (`GET /api/v1/ping`).
  Future<DeviceInfo?> ping({
    required String host,
    required int port,
    bool useTls = false,
    String? tlsFingerprint,
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    try {
      final uri = _buildUri(host, port, '/api/v1/ping', useTls: useTls);
      final client = _clientFor(
        useTls: useTls,
        expectedFingerprint: tlsFingerprint,
      );
      final request = await client.getUrl(uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>();
        return null;
      }
      final body = await utf8.decoder.bind(response).join().timeout(timeout);
      final json = jsonDecode(body) as Map<String, dynamic>;
      return DeviceInfo.fromJson(json, fallbackIp: host).copyWith(
        ip: host,
        port: port,
        useTls: useTls || (json['tls'] as bool? ?? false),
        tlsFingerprint: tlsFingerprint ?? json['tlsFingerprint']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Pairs with a PC server using a 6-digit PIN or interactive PC approval.
  Future<String?> pair({
    required String host,
    required int port,
    required String deviceId,
    required String deviceName,
    required String platform,
    String? pin,
    bool useTls = false,
    String? tlsFingerprint,
    Duration timeout = const Duration(seconds: 48),
  }) async {
    final uri = _buildUri(host, port, '/api/v1/pair', useTls: useTls);
    final client = _clientFor(
      useTls: useTls,
      expectedFingerprint: tlsFingerprint,
    );
    final request = await client.postUrl(uri).timeout(timeout);
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        if (pin != null && pin.isNotEmpty) 'pin': pin,
      }),
    );
    final response = await request.close().timeout(timeout);
    final raw = await utf8.decoder.bind(response).join().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      return null;
    }
    final json = jsonDecode(raw) as Map<String, dynamic>;
    final token = json['token']?.toString();
    return (token != null && token.isNotEmpty) ? token : null;
  }

  /// Queries existing `.part` byte offset for an interrupted upload.
  Future<int> queryUploadOffset({
    required String host,
    required int port,
    required String transferId,
    String? token,
    bool useTls = false,
    String? tlsFingerprint,
  }) async {
    final uri = _buildUri(
      host,
      port,
      '/api/v1/upload/status',
      useTls: useTls,
      queryParameters: {'transferId': transferId},
    );
    final client = _clientFor(
      useTls: useTls,
      expectedFingerprint: tlsFingerprint,
    );
    final request = await client.getUrl(uri);
    if (token != null && token.isNotEmpty) {
      request.headers.set('X-Session-Token', token);
    }
    final response = await request.close();
    final body = await utf8.decoder.bind(response).join();
    if (response.statusCode != HttpStatus.ok) return 0;
    final json = jsonDecode(body) as Map<String, dynamic>;
    return (json['receivedBytes'] as num?)?.toInt() ?? 0;
  }

  /// Streams [file] directly to `POST /api/v1/upload` with zero RAM buffering
  /// and automatic byte-offset `.part` resume.
  Future<TransferTask> uploadFile({
    required String host,
    required int port,
    required File file,
    required String transferId,
    required String deviceName,
    String relativePath = '',
    String? token,
    String? peerDeviceName,
    bool verifySha256 = false,
    bool resumeIfExists = true,
    bool useTls = false,
    String? tlsFingerprint,
    CancellationToken? cancellationToken,
    ProgressCallback? onProgress,
  }) async {
    final totalBytes = await file.length();
    final fileName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : file.path.split(Platform.pathSeparator).last;

    var offset = 0;
    if (resumeIfExists) {
      try {
        final remoteBytes = await queryUploadOffset(
          host: host,
          port: port,
          transferId: transferId,
          token: token,
          useTls: useTls,
          tlsFingerprint: tlsFingerprint,
        );
        if (remoteBytes > 0 && remoteBytes <= totalBytes) {
          offset = remoteBytes;
        }
      } catch (_) {
        offset = 0;
      }
    }

    String? sha256Hex;
    if (verifySha256) {
      sha256Hex = await computeFileSha256InIsolate(file.path);
    }

    final remainingBytes = totalBytes - offset;
    final meter = SpeedMeter(totalBytes: totalBytes, initialBytes: offset);
    final startedAt = DateTime.now();

    var task = TransferTask(
      transferId: transferId,
      fileName: fileName,
      relativePath: relativePath,
      localPath: file.path,
      totalBytes: totalBytes,
      transferredBytes: offset,
      direction: TransferDirection.upload,
      status: TransferStatus.transferring,
      peerDeviceName: peerDeviceName ?? host,
      startedAt: startedAt,
      sha256: sha256Hex,
    );
    onProgress?.call(task);

    final uri = _buildUri(host, port, '/api/v1/upload', useTls: useTls);
    final client = _clientFor(
      useTls: useTls,
      expectedFingerprint: tlsFingerprint,
    );
    final request = await client.postUrl(uri);
    request.bufferOutput = false;
    request.contentLength = remainingBytes;
    request.headers.contentType = ContentType.binary;
    request.headers.set('X-Transfer-Id', transferId);
    request.headers.set('X-File-Name', Uri.encodeComponent(fileName));
    request.headers.set('X-Relative-Path', Uri.encodeComponent(relativePath));
    request.headers.set('X-File-Size', '$totalBytes');
    request.headers.set('X-Offset', '$offset');
    request.headers.set('X-Device-Name', Uri.encodeComponent(deviceName));
    if (sha256Hex != null) {
      request.headers.set('X-Sha256', sha256Hex);
    }
    if (token != null && token.isNotEmpty) {
      request.headers.set('X-Session-Token', token);
    }

    cancellationToken?.onAbort(() {
      try {
        request.abort();
      } catch (_) {}
    });

    try {
      if (remainingBytes > 0) {
        final stream = file.openRead(offset).transform(
              ByteCountingTransformer(
                cancellationToken: cancellationToken,
                onBytes: (chunkBytes) {
                  meter.addBytes(chunkBytes);
                  if (meter.shouldEmit()) {
                    onProgress?.call(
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
            );
        await request.addStream(stream);
      }

      final response = await request.close();
      final responseBody = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Upload failed (${response.statusCode}): $responseBody',
          uri: uri,
        );
      }

      final completed = task.copyWith(
        transferredBytes: totalBytes,
        currentSpeedBps: meter.averageSpeedBps,
        averageSpeedBps: meter.averageSpeedBps,
        etaSeconds: 0,
        status: TransferStatus.completed,
        completedAt: DateTime.now(),
      );
      onProgress?.call(completed);
      return completed;
    } on TransferAbortedException catch (e) {
      final aborted = task.copyWith(
        transferredBytes: meter.transferredBytes,
        status: e.paused ? TransferStatus.paused : TransferStatus.cancelled,
      );
      onProgress?.call(aborted);
      return aborted;
    } catch (e) {
      if (cancellationToken != null && cancellationToken.isAborted) {
        final aborted = task.copyWith(
          transferredBytes: meter.transferredBytes,
          status: cancellationToken.isPaused
              ? TransferStatus.paused
              : TransferStatus.cancelled,
        );
        onProgress?.call(aborted);
        return aborted;
      }
      rethrow;
    }
  }

  /// Pulls a file from `GET /api/v1/download/:fileId` directly to `<saveDir>/.flashbeam_tmp/<id>.part`
  /// using HTTP `Range` resume and zero RAM buffering, then atomically moves to destination.
  Future<TransferTask> downloadFile({
    required String host,
    required int port,
    required String fileId,
    required String fileName,
    required String saveDirectory,
    required int totalBytes,
    String relativePath = '',
    String? token,
    String? peerDeviceName,
    String? transferId,
    bool useTls = false,
    String? tlsFingerprint,
    CancellationToken? cancellationToken,
    ProgressCallback? onProgress,
  }) async {
    final effectiveId = transferId ?? 'dl_$fileId';
    final targetFile = PathSanitizer.resolveDestinationFile(
      baseDirectory: saveDirectory,
      fileName: fileName,
      relativeDir: relativePath,
    );
    final partFile = File(
      '${targetFile.parent.parent.path}${Platform.pathSeparator}.flashbeam_tmp${Platform.pathSeparator}${PathSanitizer.sanitizeFileName(effectiveId)}.part',
    );
    // Keep temp directory strictly inside saveDirectory/.flashbeam_tmp
    final tmpDir = Directory(
      '$saveDirectory${Platform.pathSeparator}.flashbeam_tmp',
    );
    await tmpDir.create(recursive: true);
    final safePartFile = File(
      '${tmpDir.path}${Platform.pathSeparator}${PathSanitizer.sanitizeFileName(effectiveId)}.part',
    );
    if (partFile.path != safePartFile.path && await partFile.exists()) {
      await partFile.delete();
    }

    var offset = await safePartFile.exists() ? await safePartFile.length() : 0;
    if (totalBytes > 0 && offset > totalBytes) {
      await safePartFile.delete();
      offset = 0;
    }

    final meter = SpeedMeter(totalBytes: totalBytes, initialBytes: offset);
    var task = TransferTask(
      transferId: effectiveId,
      fileName: PathSanitizer.sanitizeFileName(fileName),
      relativePath: PathSanitizer.sanitizeRelativeDir(relativePath),
      localPath: targetFile.path,
      remoteFileId: fileId,
      totalBytes: totalBytes,
      transferredBytes: offset,
      direction: TransferDirection.download,
      status: TransferStatus.transferring,
      peerDeviceName: peerDeviceName ?? host,
      startedAt: DateTime.now(),
    );
    onProgress?.call(task);

    if (totalBytes > 0 && offset == totalBytes) {
      await targetFile.parent.create(recursive: true);
      final uniqueDest = await PathSanitizer.ensureUniqueFile(targetFile);
      await _moveFile(safePartFile, uniqueDest);
      final done = task.copyWith(
        localPath: uniqueDest.path,
        transferredBytes: totalBytes,
        status: TransferStatus.completed,
        completedAt: DateTime.now(),
      );
      onProgress?.call(done);
      return done;
    }

    final uri = _buildUri(
      host,
      port,
      '/api/v1/download/${Uri.encodeComponent(fileId)}',
      useTls: useTls,
    );
    final client = _clientFor(
      useTls: useTls,
      expectedFingerprint: tlsFingerprint,
    );
    final request = await client.getUrl(uri);
    if (token != null && token.isNotEmpty) {
      request.headers.set('X-Session-Token', token);
    }
    if (offset > 0) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-');
    }

    HttpClientResponse? response;
    IOSink? sink;
    cancellationToken?.onAbort(() {
      try {
        request.abort();
      } catch (_) {}
    });

    try {
      response = await request.close();
      final isPartial = response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok && !isPartial) {
        final err = await utf8.decoder.bind(response).join();
        throw HttpException(
          'Download failed (${response.statusCode}): $err',
          uri: uri,
        );
      }

      if (offset > 0 && !isPartial) {
        // Server ignored Range header; restart cleanly from 0.
        offset = 0;
      }

      sink = safePartFile.openWrite(
        mode: (offset > 0 && isPartial)
            ? FileMode.writeOnlyAppend
            : FileMode.writeOnly,
      );

      await sink.addStream(
        response.transform(
          ByteCountingTransformer(
            cancellationToken: cancellationToken,
            onBytes: (chunkBytes) {
              meter.addBytes(chunkBytes);
              if (meter.shouldEmit()) {
                onProgress?.call(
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

      await targetFile.parent.create(recursive: true);
      final uniqueDest = await PathSanitizer.ensureUniqueFile(targetFile);
      await _moveFile(safePartFile, uniqueDest);

      final finalLen = await uniqueDest.length();
      final done = task.copyWith(
        localPath: uniqueDest.path,
        fileName: uniqueDest.uri.pathSegments.last,
        transferredBytes: finalLen,
        currentSpeedBps: meter.averageSpeedBps,
        averageSpeedBps: meter.averageSpeedBps,
        etaSeconds: 0,
        status: TransferStatus.completed,
        completedAt: DateTime.now(),
      );
      onProgress?.call(done);
      return done;
    } on TransferAbortedException catch (e) {
      await _safeCloseSink(sink);
      if (!e.paused && await safePartFile.exists()) {
        await safePartFile.delete();
      }
      final aborted = task.copyWith(
        transferredBytes: meter.transferredBytes,
        status: e.paused ? TransferStatus.paused : TransferStatus.cancelled,
      );
      onProgress?.call(aborted);
      return aborted;
    } catch (e) {
      await _safeCloseSink(sink);
      if (cancellationToken != null && cancellationToken.isAborted) {
        if (!cancellationToken.isPaused && await safePartFile.exists()) {
          await safePartFile.delete();
        }
        final aborted = task.copyWith(
          transferredBytes: meter.transferredBytes,
          status: cancellationToken.isPaused
              ? TransferStatus.paused
              : TransferStatus.cancelled,
        );
        onProgress?.call(aborted);
        return aborted;
      }
      rethrow;
    }
  }

  Future<void> _moveFile(File source, File destination) async {
    try {
      await source.rename(destination.path);
    } on FileSystemException {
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
}
