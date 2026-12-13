import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flash_beam/core/discovery/pairing_manager.dart';
import 'package:flash_beam/core/network/flashbeam_client.dart';
import 'package:flash_beam/core/network/flashbeam_server.dart';
import 'package:flash_beam/core/network/outgoing_file_registry.dart';
import 'package:flash_beam/core/platform/clipboard_watcher.dart';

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
}
