import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flash_beam/core/discovery/pairing_manager.dart';
import 'package:flash_beam/core/models/transfer_models.dart';
import 'package:flash_beam/core/network/flashbeam_client.dart';
import 'package:flash_beam/core/network/flashbeam_server.dart';
import 'package:flash_beam/core/network/outgoing_file_registry.dart';
import 'package:flash_beam/core/network/ws_client.dart';
import 'package:flash_beam/core/network/ws_hub.dart';
import 'package:flash_beam/core/transfer/isolate_workers.dart';

Future<File> _createDeterministicFile(File target, int sizeBytes) async {
  await target.parent.create(recursive: true);
  final sink = target.openWrite();
  const chunkSize = 65536;
  var written = 0;
  var seed = 43;
  while (written < sizeBytes) {
    final toWrite = (sizeBytes - written) < chunkSize
        ? (sizeBytes - written)
        : chunkSize;
    final buf = Uint8List(toWrite);
    for (var i = 0; i < toWrite; i++) {
      seed = (seed * 19 + i) & 0xFF;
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
  group('WebSocket Hub, Clipboard Sync & PC->Mobile Pull', () {
    late Directory pcDir;
    late Directory mobileDir;
    late PairingManager pairing;
    late OutgoingFileRegistry registry;
    late WebSocketHub wsHub;
    late FlashBeamServer server;
    late FlashBeamClient client;
    late WsClient wsClient;
    late int port;
    late String token;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      pcDir = await Directory.systemTemp.createTemp('fb_ws_pc_');
      mobileDir = await Directory.systemTemp.createTemp('fb_ws_mob_');

      pairing = PairingManager(prefs);
      registry = OutgoingFileRegistry();
      wsHub = WebSocketHub();

      server = FlashBeamServer(
        deviceId: 'pc-ws-id',
        deviceName: 'Desktop-WS',
        saveDirectory: pcDir.path,
        port: 0,
        tokenValidator: pairing.validateToken,
        pairHandler: (body) => pairing.handleIncomingPair(
          body,
          serverDeviceId: 'pc-ws-id',
          serverDeviceName: 'Desktop-WS',
        ),
        downloadLookup: registry.lookup,
        wsUpgradeHandler: (req) => wsHub.handleUpgrade(
          req,
          serverDeviceId: 'pc-ws-id',
          serverDeviceName: 'Desktop-WS',
        ),
      );
      port = await server.start();
      client = FlashBeamClient();
      wsClient = WsClient(deviceId: 'mob-1', deviceName: 'Galaxy S24');

      token = (await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'mob-1',
        deviceName: 'Galaxy S24',
        platform: 'android',
        pin: pairing.currentPin,
      ))!;
    });

    tearDown(() async {
      await wsClient.dispose();
      client.close(force: true);
      await wsHub.dispose();
      await server.dispose();
      await pairing.dispose();
      if (await pcDir.exists()) await pcDir.delete(recursive: true);
      if (await mobileDir.exists()) await mobileDir.delete(recursive: true);
    });

    test('rejects unauthorized WebSocket and relays 2-way clipboard sync',
        () async {
      await expectLater(
        () => WebSocket.connect('ws://127.0.0.1:$port/api/v1/ws?token=invalid'),
        throwsA(isA<WebSocketException>()),
      );

      final connectedCompleter = Completer<void>();
      final stateSub = wsClient.stateStream.listen((state) {
        if (state == WsConnectionState.connected &&
            !connectedCompleter.isCompleted) {
          connectedCompleter.complete();
        }
      });

      await wsClient.connect(host: '127.0.0.1', port: port, token: token);
      await connectedCompleter.future.timeout(const Duration(seconds: 5));
      await stateSub.cancel();

      // Mobile -> PC clipboard
      final pcClipboardFuture = wsHub.clipboardStream.first;
      expect(wsClient.sendClipboard('https://flashbeam.local/demo'), isTrue);
      final receivedOnPc =
          await pcClipboardFuture.timeout(const Duration(seconds: 5));
      expect(receivedOnPc.text, 'https://flashbeam.local/demo');

      // PC -> Mobile clipboard
      final mobClipboardFuture = wsClient.clipboardStream.first;
      wsHub.broadcastClipboard(
        text: 'PC snippet 123',
        sourceDeviceName: 'Desktop-WS',
      );
      final receivedOnMob =
          await mobClipboardFuture.timeout(const Duration(seconds: 5));
      expect(receivedOnMob.text, 'PC snippet 123');
      expect(receivedOnMob.sourceDeviceName, 'Desktop-WS');
    });

    test('pushes outgoing_offer over WS and pulls 12 MB file with SHA-256 match',
        () async {
      const sizeBytes = 12 * 1024 * 1024;
      final sourceFile = await _createDeterministicFile(
        File(p.join(pcDir.path, 'outgoing_movie.mp4')),
        sizeBytes,
      );
      final expectedHash = await computeFileSha256InIsolate(sourceFile.path);

      await wsClient.connect(host: '127.0.0.1', port: port, token: token);
      // Wait until hub registers connected peer
      while (wsHub.connectedPeers.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      final offerFuture = wsClient.outgoingOffers.first;
      final batch = await registry.registerSingleFile(
        file: sourceFile,
        senderName: 'Desktop-WS',
        relativePath: 'Movies',
      );
      wsHub.broadcastOutgoingOffer(batch);

      final receivedOffer =
          await offerFuture.timeout(const Duration(seconds: 5));
      expect(receivedOffer.files.length, 1);

      final offeredFile = receivedOffer.files.first;
      final result = await client.downloadFile(
        host: '127.0.0.1',
        port: port,
        fileId: offeredFile.fileId,
        fileName: offeredFile.fileName,
        saveDirectory: mobileDir.path,
        totalBytes: offeredFile.fileSize,
        relativePath: offeredFile.relativePath,
        token: token,
      );

      expect(result.status, TransferStatus.completed);
      expect(result.transferredBytes, sizeBytes);

      final savedFile =
          File(p.join(mobileDir.path, 'Movies', 'outgoing_movie.mp4'));
      expect(await savedFile.exists(), isTrue);
      expect(await computeFileSha256InIsolate(savedFile.path), expectedHash);
    });

    test('resumes interrupted download using HTTP Range 206 Partial Content',
        () async {
      const totalSize = 10 * 1024 * 1024;
      const preDownloaded = 3 * 1024 * 1024;
      final sourceFile = await _createDeterministicFile(
        File(p.join(pcDir.path, 'range_clip.bin')),
        totalSize,
      );
      final expectedHash = await computeFileSha256InIsolate(sourceFile.path);

      final batch = await registry.registerSingleFile(
        file: sourceFile,
        senderName: 'Desktop-WS',
      );
      final offer = batch.files.first;

      // Pre-seed 3 MB .part file in mobile tmp directory
      final partFile = File(
        p.join(mobileDir.path, '.flashbeam_tmp', 'dl_${offer.fileId}.part'),
      );
      await partFile.parent.create(recursive: true);
      final sink = partFile.openWrite();
      await sink.addStream(sourceFile.openRead(0, preDownloaded));
      await sink.flush();
      await sink.close();

      final result = await client.downloadFile(
        host: '127.0.0.1',
        port: port,
        fileId: offer.fileId,
        fileName: offer.fileName,
        saveDirectory: mobileDir.path,
        totalBytes: totalSize,
        token: token,
      );

      expect(result.status, TransferStatus.completed);
      expect(result.transferredBytes, totalSize);

      final saved = File(p.join(mobileDir.path, 'range_clip.bin'));
      expect(await saved.exists(), isTrue);
      expect(await saved.length(), totalSize);
      expect(await computeFileSha256InIsolate(saved.path), expectedHash);
    });
  });
}
