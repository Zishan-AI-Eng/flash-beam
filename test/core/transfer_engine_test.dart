import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:flash_beam/core/models/transfer_models.dart';
import 'package:flash_beam/core/network/flashbeam_client.dart';
import 'package:flash_beam/core/network/flashbeam_server.dart';
import 'package:flash_beam/core/transfer/isolate_workers.dart';
import 'package:flash_beam/core/transfer/path_sanitizer.dart';
import 'package:flash_beam/core/transfer/speed_meter.dart';
import 'package:flash_beam/core/transfer/transfer_queue_manager.dart';

Future<File> _createDeterministicFile(File target, int sizeBytes) async {
  await target.parent.create(recursive: true);
  final sink = target.openWrite();
  const chunkSize = 65536;
  var written = 0;
  var seed = 17;
  while (written < sizeBytes) {
    final toWrite = (sizeBytes - written) < chunkSize
        ? (sizeBytes - written)
        : chunkSize;
    final buf = Uint8List(toWrite);
    for (var i = 0; i < toWrite; i++) {
      seed = (seed * 31 + i) & 0xFF;
      buf[i] = seed;
    }
    sink.add(buf);
    written += toWrite;
  }
  await sink.flush();
  await sink.close();
  return target;
}

void main() {
  group('PathSanitizer', () {
    test('blocks traversal segments and strips drive prefixes', () async {
      final tempDir = await Directory.systemTemp.createTemp('fb_sanitize_');
      addTearDown(() => tempDir.delete(recursive: true));

      expect(
        () => PathSanitizer.resolveDestinationFile(
          baseDirectory: tempDir.path,
          fileName: 'secret.txt',
          relativeDir: '../../Windows/System32',
        ),
        throwsArgumentError,
      );

      final safe = PathSanitizer.resolveDestinationFile(
        baseDirectory: tempDir.path,
        fileName: Uri.encodeComponent('vacation photo.jpg'),
        relativeDir: Uri.encodeComponent('Trip/2026/Day 1'),
      );
      expect(
        p.isWithin(tempDir.path, safe.path),
        isTrue,
      );
      expect(p.basename(safe.path), 'vacation photo.jpg');
    });

    test('resolves filename collisions without overwriting', () async {
      final tempDir = await Directory.systemTemp.createTemp('fb_collide_');
      addTearDown(() => tempDir.delete(recursive: true));

      final first = File(p.join(tempDir.path, 'video.mp4'));
      await first.writeAsString('one');

      final next = await PathSanitizer.ensureUniqueFile(first);
      expect(p.basename(next.path), 'video (1).mp4');
    });
  });

  group('SpeedMeter', () {
    test('throttles UI emissions and evaluates 5 GHz advisory accurately', () {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      final meter = SpeedMeter(
        totalBytes: 80 * 1024 * 1024,
        throttleMs: 120,
        clock: () => now,
      );

      expect(meter.shouldEmit(), isTrue);
      now = now.add(const Duration(milliseconds: 50));
      expect(meter.shouldEmit(), isFalse);
      now = now.add(const Duration(milliseconds: 80));
      expect(meter.shouldEmit(), isTrue);

      // Simulate 6 seconds elapsed with only 12 MB transferred (~2 MB/s < 12 MB/s)
      now = DateTime(2026, 1, 1, 12, 0, 6);
      meter.addBytes(12 * 1024 * 1024);
      expect(meter.shouldShowFiveGhzHint, isTrue);

      // Simulate burst exceeding 12 MB/s rolling speed
      now = now.add(const Duration(milliseconds: 500));
      meter.addBytes(30 * 1024 * 1024);
      expect(meter.currentSpeedBps, greaterThan(12 * 1024 * 1024));
      expect(meter.shouldShowFiveGhzHint, isFalse);
    });
  });

  group('Loopback Streaming Engine', () {
    late Directory srcDir;
    late Directory dstDir;
    late FlashBeamServer server;
    late FlashBeamClient client;
    late int port;

    setUp(() async {
      srcDir = await Directory.systemTemp.createTemp('fb_src_');
      dstDir = await Directory.systemTemp.createTemp('fb_dst_');
      server = FlashBeamServer(
        deviceId: 'pc-test-id',
        deviceName: 'Test-PC',
        saveDirectory: dstDir.path,
        port: 0,
        verifySha256: true,
      );
      port = await server.start();
      client = FlashBeamClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.dispose();
      if (await srcDir.exists()) await srcDir.delete(recursive: true);
      if (await dstDir.exists()) await dstDir.delete(recursive: true);
    });

    test('streams 16 MB binary payload with SHA-256 match and no .part leftover',
        () async {
      const fileSize = 16 * 1024 * 1024;
      final sourceFile = await _createDeterministicFile(
        File(p.join(srcDir.path, 'loopback_16mb.bin')),
        fileSize,
      );
      final expectedHash = await computeFileSha256InIsolate(sourceFile.path);

      final sw = Stopwatch()..start();
      final result = await client.uploadFile(
        host: '127.0.0.1',
        port: port,
        file: sourceFile,
        transferId: 'tx-16mb',
        deviceName: 'Pixel-Test',
        relativePath: 'Benchmarks',
        verifySha256: true,
      );
      sw.stop();

      final mbPerSec =
          (fileSize / (1024 * 1024)) / (sw.elapsedMicroseconds / 1e6);
      // ignore: avoid_print
      print('Loopback 16 MB throughput: ${mbPerSec.toStringAsFixed(1)} MB/s');

      expect(result.status, TransferStatus.completed);
      expect(result.transferredBytes, fileSize);

      final receivedFile =
          File(p.join(dstDir.path, 'Benchmarks', 'loopback_16mb.bin'));
      expect(await receivedFile.exists(), isTrue);
      expect(await receivedFile.length(), fileSize);
      expect(
        await computeFileSha256InIsolate(receivedFile.path),
        expectedHash,
      );

      final tmpPart =
          File(p.join(dstDir.path, '.flashbeam_tmp', 'tx-16mb.part'));
      expect(await tmpPart.exists(), isFalse);
    });

    test('resumes interrupted .part upload from exact byte offset', () async {
      const totalSize = 10 * 1024 * 1024;
      const preWritten = 4 * 1024 * 1024;
      final sourceFile = await _createDeterministicFile(
        File(p.join(srcDir.path, 'resume_10mb.bin')),
        totalSize,
      );
      final expectedHash = await computeFileSha256InIsolate(sourceFile.path);

      // Seed .part with first 4 MB to simulate an interrupted earlier transfer.
      final tmpPart =
          File(p.join(dstDir.path, '.flashbeam_tmp', 'tx-resume-1.part'));
      await tmpPart.parent.create(recursive: true);
      final partSink = tmpPart.openWrite();
      await partSink.addStream(sourceFile.openRead(0, preWritten));
      await partSink.flush();
      await partSink.close();

      final serverOffset = await client.queryUploadOffset(
        host: '127.0.0.1',
        port: port,
        transferId: 'tx-resume-1',
      );
      expect(serverOffset, preWritten);

      final result = await client.uploadFile(
        host: '127.0.0.1',
        port: port,
        file: sourceFile,
        transferId: 'tx-resume-1',
        deviceName: 'Pixel-Test',
        verifySha256: true,
        resumeIfExists: true,
      );
      expect(result.status, TransferStatus.completed);

      final savedFile = File(p.join(dstDir.path, 'resume_10mb.bin'));
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.length(), totalSize);
      expect(await computeFileSha256InIsolate(savedFile.path), expectedHash);
    });

    test('executes 6-file batch via parallel pool (maxConcurrency=3)',
        () async {
      final queue = TransferQueueManager(client: client, maxConcurrency: 3);
      addTearDown(queue.dispose);

      const fileSize = 2 * 1024 * 1024;
      final expectedHashes = <String, String>{};
      for (var i = 1; i <= 6; i++) {
        final name = 'batch_$i.bin';
        final f = await _createDeterministicFile(
          File(p.join(srcDir.path, name)),
          fileSize + (i * 1024),
        );
        expectedHashes[name] = await computeFileSha256InIsolate(f.path);
        queue.enqueueUpload(
          host: '127.0.0.1',
          port: port,
          file: f,
          fileSize: await f.length(),
          fileName: name,
          deviceName: 'Pixel-Test',
          verifySha256: true,
        );
      }

      final completer = Completer<void>();
      final sub = queue.tasksStream.listen((tasks) {
        if (tasks.length == 6 &&
            tasks.every((t) => t.status == TransferStatus.completed) &&
            !completer.isCompleted) {
          completer.complete();
        }
      });
      await completer.future.timeout(const Duration(seconds: 30));
      await sub.cancel();

      for (final entry in expectedHashes.entries) {
        final saved = File(p.join(dstDir.path, entry.key));
        expect(await saved.exists(), isTrue);
        expect(await computeFileSha256InIsolate(saved.path), entry.value);
      }
    });
  });
}
