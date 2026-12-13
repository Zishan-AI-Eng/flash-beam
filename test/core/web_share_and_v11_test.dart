import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flash_beam/core/discovery/network_interface_resolver.dart';
import 'package:flash_beam/core/discovery/pairing_manager.dart';
import 'package:flash_beam/core/discovery/qr_pairing_payload.dart';
import 'package:flash_beam/core/models/transfer_models.dart';
import 'package:flash_beam/core/network/flashbeam_client.dart';
import 'package:flash_beam/core/network/flashbeam_server.dart';
import 'package:flash_beam/core/network/outgoing_file_registry.dart';
import 'package:flash_beam/core/network/tls_certificate_service.dart';
import 'package:flash_beam/core/network/ws_client.dart';
import 'package:flash_beam/core/network/ws_hub.dart';
import 'package:flash_beam/core/platform/android_media_service.dart';
import 'package:flash_beam/core/platform/clipboard_watcher.dart';
import 'package:flash_beam/core/platform/usb_bridge_service.dart';
import 'package:flash_beam/core/transfer/isolate_workers.dart';
import 'package:flash_beam/core/transfer/transfer_queue_manager.dart';

void main() {
  group('Browser Web Share & ClipboardWatcher', () {
    late Directory dstDir;
    late PairingManager pairing;
    late OutgoingFileRegistry registry;
    late FlashBeamServer server;
    late FlashBeamClient client;
    late int port;
    String? lastHttpClipText;
    String? lastHttpClipSender;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      dstDir = await Directory.systemTemp.createTemp('fb_web_');
      pairing = PairingManager(prefs);
      registry = OutgoingFileRegistry();
      lastHttpClipText = null;
      lastHttpClipSender = null;

      server = FlashBeamServer(
        deviceId: 'pc-web-1',
        deviceName: 'WebHost-PC',
        saveDirectory: dstDir.path,
        port: 0,
        webShareEnabled: true,
        tokenValidator: pairing.validateToken,
        pairHandler: (body) => pairing.handleIncomingPair(
          body,
          serverDeviceId: 'pc-web-1',
          serverDeviceName: 'WebHost-PC',
        ),
        downloadLookup: registry.lookup,
        offersListProvider: () =>
            registry.entries.map((e) => e.offer.toJson()).toList(),
        onHttpClipboardReceived: (text, sender) {
          lastHttpClipText = text;
          lastHttpClipSender = sender;
        },
      );
      port = await server.start();
      client = FlashBeamClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.dispose();
      await pairing.dispose();
      if (await dstDir.exists()) await dstDir.delete(recursive: true);
    });

    test('serves guest web drop HTML on GET / and returns 404 when disabled',
        () async {
      final http = HttpClient();
      addTearDown(() => http.close(force: true));

      final req1 = await http.getUrl(Uri.http('127.0.0.1:$port', '/'));
      final res1 = await req1.close();
      final html = await utf8.decoder.bind(res1).join();
      expect(res1.statusCode, HttpStatus.ok);
      expect(html, contains('FlashBeam Guest Drop'));
      expect(html, contains('WebHost-PC'));

      server.webShareEnabled = false;
      final req2 = await http.getUrl(Uri.http('127.0.0.1:$port', '/'));
      final res2 = await req2.close();
      await res2.drain<void>();
      expect(res2.statusCode, HttpStatus.notFound);
    });

    test('serves authenticated /api/v1/offers and accepts /api/v1/clipboard',
        () async {
      final token = (await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'guest-browser-1',
        deviceName: 'Browser Guest',
        platform: 'web',
        pin: pairing.currentPin,
      ))!;

      final sample = File(p.join(dstDir.path, 'guest_doc.pdf'));
      await sample.writeAsString('pdf-bytes');
      await registry.registerSingleFile(file: sample, senderName: 'WebHost-PC');

      final http = HttpClient();
      addTearDown(() => http.close(force: true));

      final offersReq =
          await http.getUrl(Uri.http('127.0.0.1:$port', '/api/v1/offers'));
      offersReq.headers.set('X-Session-Token', token);
      final offersRes = await offersReq.close();
      final offersJson =
          jsonDecode(await utf8.decoder.bind(offersRes).join()) as Map;
      expect(offersRes.statusCode, HttpStatus.ok);
      expect((offersJson['files'] as List).length, 1);
      expect((offersJson['files'] as List).first['fileName'], 'guest_doc.pdf');

      final clipReq =
          await http.postUrl(Uri.http('127.0.0.1:$port', '/api/v1/clipboard'));
      clipReq.headers.contentType = ContentType.json;
      clipReq.headers.set('X-Session-Token', token);
      clipReq.write(jsonEncode({
        'text': 'https://flashbeam.app',
        'sourceDeviceName': 'Safari iPhone',
      }));
      final clipRes = await clipReq.close();
      await clipRes.drain<void>();
      expect(clipRes.statusCode, HttpStatus.ok);
      expect(lastHttpClipText, 'https://flashbeam.app');
      expect(lastHttpClipSender, 'Safari iPhone');
    });

    test('ClipboardWatcher suppresses remote echo loops and emits local edits',
        () async {
      final emitted = <String>[];
      String? currentClip = 'initial';
      final watcher = ClipboardWatcher(
        onLocalClipboardChanged: emitted.add,
        readClipboard: () async => currentClip,
      );
      addTearDown(watcher.dispose);

      await watcher.setEnabled(true);
      // Initial baseline must not trigger send
      watcher.evaluateSnapshot('initial');
      expect(emitted, isEmpty);

      // Remote text written locally must not echo back
      watcher.recordRemoteClipboard('from-phone-123');
      watcher.evaluateSnapshot('from-phone-123');
      expect(emitted, isEmpty);

      // Genuine new local copy must emit once
      watcher.evaluateSnapshot('new-local-link');
      watcher.evaluateSnapshot('new-local-link');
      expect(emitted, ['new-local-link']);
    });
  });

  group('Auto-Resume & USB Cable Direct Mode', () {
    test('NetworkInterfaceResolver prioritizes USB Tethering over Wi-Fi', () {
      final list = [
        NetworkInterfaceResolver.scoreCandidate('Wi-Fi', '192.168.43.20'),
        NetworkInterfaceResolver.scoreCandidate(
          'Remote NDIS based Internet Sharing Device',
          '192.168.42.129',
        ),
      ]..sort((a, b) => b.score.compareTo(a.score));

      expect(list.first.isUsbTethering, isTrue);
      expect(list.first.ip, '192.168.42.129');
      expect(list.last.isUsbTethering, isFalse);
    });

    test('UsbBridgeService parses adb devices output', () {
      const adbOut = '''
List of devices attached
R58N1234ABC\tdevice
emulator-5554\toffline
192.168.1.5:5555\tunauthorized
''';
      expect(
        UsbBridgeService.parseAdbDevicesOutput(adbOut),
        ['R58N1234ABC'],
      );
    });

    test('TransferQueueManager auto-retries transient failure and completes',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('fb_retry_');
      addTearDown(() => tempDir.delete(recursive: true));

      final sampleFile = File(p.join(tempDir.path, 'retry.bin'));
      await sampleFile.writeAsBytes(List<int>.filled(4096, 7));

      final pairingPrefs = await () async {
        SharedPreferences.setMockInitialValues({});
        return SharedPreferences.getInstance();
      }();
      final pairing = PairingManager(pairingPrefs);
      addTearDown(pairing.dispose);

      final server = FlashBeamServer(
        deviceId: 'pc-retry',
        deviceName: 'Retry-PC',
        saveDirectory: tempDir.path,
        port: 0,
      );
      final port = await server.start();
      addTearDown(server.dispose);

      // Pause server briefly so first upload fails with 503, then resume before retry!
      server.pauseAccepting();

      final client = FlashBeamClient();
      addTearDown(() => client.close(force: true));
      final queue = TransferQueueManager(
        client: client,
        maxAutoRetries: 3,
        retryBackoff: const [Duration(milliseconds: 150)],
      );
      addTearDown(queue.dispose);

      final completed = Completer<TransferTask>();
      final sub = queue.tasksStream.listen((tasks) {
        if (tasks.isNotEmpty &&
            tasks.first.status == TransferStatus.completed &&
            !completed.isCompleted) {
          completed.complete(tasks.first);
        }
      });
      addTearDown(sub.cancel);

      queue.enqueueUpload(
        host: '127.0.0.1',
        port: port,
        file: sampleFile,
        fileSize: 4096,
        fileName: 'retry.bin',
        deviceName: 'Phone',
      );

      // Wait briefly so first attempt hits 503 and enters auto-retry pause, then resume server.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      server.resumeAccepting();

      final doneTask =
          await completed.future.timeout(const Duration(seconds: 10));
      expect(doneTask.status, TransferStatus.completed);
    });
  });

  group('Optional Pinned LAN TLS & RecentMediaItem', () {
    test('parses RecentMediaItem and QR TLS fingerprint payload', () {
      final item = RecentMediaItem.fromMap({
        'uri': 'content://media/external/images/media/42',
        'name': 'IMG_2026.jpg',
        'size': 2048000,
        'isVideo': false,
        'thumbnailBase64': base64Encode([1, 2, 3]),
      });
      expect(item, isNotNull);
      expect(item!.name, 'IMG_2026.jpg');
      expect(item.thumbnailBytes, [1, 2, 3]);

      const payload = QrPairingPayload(
        ip: '192.168.43.10',
        port: 52525,
        pin: '654321',
        deviceId: 'pc-tls',
        deviceName: 'My PC',
        useTls: true,
        tlsFingerprint: 'abcdef012345',
      );
      final parsed = QrPairingPayload.tryParse(payload.encode());
      expect(parsed, isNotNull);
      expect(parsed!.useTls, isTrue);
      expect(parsed.tlsFingerprint, 'abcdef012345');
    });

    test('streams encrypted HTTPS upload and WSS clipboard with pinned cert',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final tempDir = await Directory.systemTemp.createTemp('fb_tls_');
      addTearDown(() => tempDir.delete(recursive: true));

      final identity = await TlsCertificateService.loadOrGenerate(prefs);
      expect(identity.sha256Fingerprint.length, 64);

      final pairing = PairingManager(prefs);
      addTearDown(pairing.dispose);
      final wsHub = WebSocketHub();
      addTearDown(wsHub.dispose);

      final server = FlashBeamServer(
        deviceId: 'pc-tls-1',
        deviceName: 'TLS-PC',
        saveDirectory: tempDir.path,
        port: 0,
        useTls: true,
        securityContext: identity.toSecurityContext(),
        tlsFingerprint: identity.sha256Fingerprint,
        tokenValidator: pairing.validateToken,
        pairHandler: (body) => pairing.handleIncomingPair(
          body,
          serverDeviceId: 'pc-tls-1',
          serverDeviceName: 'TLS-PC',
        ),
        wsUpgradeHandler: (req) => wsHub.handleUpgrade(
          req,
          serverDeviceId: 'pc-tls-1',
          serverDeviceName: 'TLS-PC',
        ),
      );
      final port = await server.start();
      addTearDown(server.dispose);

      final client = FlashBeamClient();
      addTearDown(() => client.close(force: true));

      final info = await client.ping(
        host: '127.0.0.1',
        port: port,
        useTls: true,
        tlsFingerprint: identity.sha256Fingerprint,
      );
      expect(info, isNotNull);
      expect(info!.useTls, isTrue);

      final token = await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'mob-tls',
        deviceName: 'Pixel TLS',
        platform: 'android',
        pin: pairing.currentPin,
        useTls: true,
        tlsFingerprint: identity.sha256Fingerprint,
      );
      expect(token, isNotNull);

      final wsClient = WsClient(deviceId: 'mob-tls', deviceName: 'Pixel TLS');
      addTearDown(wsClient.dispose);
      await wsClient.connect(
        host: '127.0.0.1',
        port: port,
        token: token!,
        useTls: true,
        tlsFingerprint: identity.sha256Fingerprint,
      );
      final clipFuture = wsHub.clipboardStream.first;
      while (wsClient.state != WsConnectionState.connected) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(wsClient.sendClipboard('encrypted-secret-link'), isTrue);
      final received = await clipFuture.timeout(const Duration(seconds: 5));
      expect(received.text, 'encrypted-secret-link');

      final src = File(p.join(tempDir.path, 'secret.bin'));
      await src.writeAsBytes(List<int>.generate(256 * 1024, (i) => i & 0xFF));
      final expectedHash = await computeFileSha256InIsolate(src.path);

      final uploaded = await client.uploadFile(
        host: '127.0.0.1',
        port: port,
        file: src,
        transferId: 'tls-up-1',
        deviceName: 'Pixel TLS',
        relativePath: 'Encrypted',
        token: token,
        useTls: true,
        tlsFingerprint: identity.sha256Fingerprint,
      );
      expect(uploaded.status, TransferStatus.completed);

      final saved = File(p.join(tempDir.path, 'Encrypted', 'secret.bin'));
      expect(await saved.exists(), isTrue);
      expect(await computeFileSha256InIsolate(saved.path), expectedHash);
    });
  });
}
