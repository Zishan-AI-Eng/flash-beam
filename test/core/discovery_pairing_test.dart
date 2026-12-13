import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flash_beam/core/discovery/last_host_probe.dart';
import 'package:flash_beam/core/discovery/network_interface_resolver.dart';
import 'package:flash_beam/core/discovery/pairing_manager.dart';
import 'package:flash_beam/core/discovery/qr_pairing_payload.dart';
import 'package:flash_beam/core/models/transfer_models.dart';
import 'package:flash_beam/core/network/flashbeam_client.dart';
import 'package:flash_beam/core/network/flashbeam_server.dart';

void main() {
  group('NetworkInterfaceResolver', () {
    test('deprioritizes virtual/tunnel adapters and prioritizes hotspot Wi-Fi', () {
      final candidates = [
        NetworkInterfaceResolver.scoreCandidate('vEthernet (WSL)', '172.24.16.1'),
        NetworkInterfaceResolver.scoreCandidate('Tailscale', '100.88.10.2'),
        NetworkInterfaceResolver.scoreCandidate('DockerNAT', '172.17.0.1'),
        NetworkInterfaceResolver.scoreCandidate('Local Area Connection* 10', '169.254.12.5'),
        NetworkInterfaceResolver.scoreCandidate('Wi-Fi', '192.168.43.120'),
      ]..sort((a, b) => b.score.compareTo(a.score));

      expect(candidates.first.ip, '192.168.43.120');
      expect(candidates.first.broadcastIp, '192.168.43.255');
      expect(candidates.first.isVirtual, isFalse);

      expect(candidates[1].isVirtual, isTrue);
      expect(candidates.last.ip, '169.254.12.5');
    });
  });

  group('QrPairingPayload', () {
    test('round-trips compact pipe format and flashbeam URI format', () {
      const original = QrPairingPayload(
        ip: '192.168.43.55',
        port: 52525,
        pin: '482910',
        deviceId: 'pc-uuid-123',
        deviceName: 'Workstation PC',
      );
      final encoded = original.encode();
      final decoded = QrPairingPayload.tryParse(encoded);
      expect(decoded, isNotNull);
      expect(decoded!.ip, original.ip);
      expect(decoded.port, original.port);
      expect(decoded.pin, original.pin);
      expect(decoded.deviceId, original.deviceId);
      expect(decoded.deviceName, original.deviceName);

      final bare = QrPairingPayload.tryParse('192.168.137.1|52525|112233|pc-1');
      expect(bare, isNotNull);
      expect(bare!.pin, '112233');

      final uriParsed = QrPairingPayload.tryParse(
        'flashbeam://pair?ip=192.168.43.9&port=52525&pin=998877&deviceId=pc-2',
      );
      expect(uriParsed, isNotNull);
      expect(uriParsed!.ip, '192.168.43.9');

      expect(QrPairingPayload.tryParse('invalid-qr'), isNull);
    });
  });

  group('PairingManager, Token Auth & LastHostProbe', () {
    late Directory dstDir;
    late Directory srcDir;
    late PairingManager pairing;
    late FlashBeamServer server;
    late FlashBeamClient client;
    late int port;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      dstDir = await Directory.systemTemp.createTemp('fb_pair_dst_');
      srcDir = await Directory.systemTemp.createTemp('fb_pair_src_');

      pairing = PairingManager(prefs);
      server = FlashBeamServer(
        deviceId: 'pc-pair-id',
        deviceName: 'Desktop-Pair',
        saveDirectory: dstDir.path,
        port: 0,
        tokenValidator: pairing.validateToken,
        pairHandler: (body) => pairing.handleIncomingPair(
          body,
          serverDeviceId: 'pc-pair-id',
          serverDeviceName: 'Desktop-Pair',
        ),
      );
      port = await server.start();
      client = FlashBeamClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.dispose();
      await pairing.dispose();
      if (await dstDir.exists()) await dstDir.delete(recursive: true);
      if (await srcDir.exists()) await srcDir.delete(recursive: true);
    });

    test('valid PIN issues token, unlocks upload, and revocation blocks access',
        () async {
      final sampleFile = File(p.join(srcDir.path, 'hello.txt'));
      await sampleFile.writeAsString('flashbeam auth test');

      // Unauthenticated upload must fail with 401
      await expectLater(
        () => client.uploadFile(
          host: '127.0.0.1',
          port: port,
          file: sampleFile,
          transferId: 'unauth-1',
          deviceName: 'Android',
          resumeIfExists: false,
        ),
        throwsA(isA<HttpException>()),
      );

      // Wrong PIN rejected
      final badToken = await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'phone-1',
        deviceName: 'Pixel 8',
        platform: 'android',
        pin: '000000',
      );
      expect(badToken, isNull);

      // Correct PIN succeeds
      final token = await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'phone-1',
        deviceName: 'Pixel 8',
        platform: 'android',
        pin: pairing.currentPin,
      );
      expect(token, isNotNull);
      expect(token!.length, 64);

      // Authenticated upload succeeds
      final uploaded = await client.uploadFile(
        host: '127.0.0.1',
        port: port,
        file: sampleFile,
        transferId: 'auth-1',
        deviceName: 'Pixel 8',
        token: token,
      );
      expect(uploaded.status, TransferStatus.completed);

      // Revoking token immediately blocks subsequent uploads
      await pairing.revokeTrusted('phone-1');
      await expectLater(
        () => client.uploadFile(
          host: '127.0.0.1',
          port: port,
          file: sampleFile,
          transferId: 'revoked-1',
          deviceName: 'Pixel 8',
          token: token,
          resumeIfExists: false,
        ),
        throwsA(isA<HttpException>()),
      );
    });

    test('supports interactive one-tap approval when no PIN is supplied', () async {
      PendingPairRequest? captured;
      pairing.setApprovalCallback((req) async {
        captured = req;
        return req.deviceName == 'Approved Phone';
      });

      final rejected = await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'phone-bad',
        deviceName: 'Unknown Phone',
        platform: 'android',
      );
      expect(rejected, isNull);
      expect(captured?.deviceId, 'phone-bad');

      final approved = await client.pair(
        host: '127.0.0.1',
        port: port,
        deviceId: 'phone-good',
        deviceName: 'Approved Phone',
        platform: 'android',
      );
      expect(approved, isNotNull);
    });

    test('LastHostProbe discovers running PC server via fast ping', () async {
      final probe = LastHostProbe(client);
      final found = await probe.probe(ip: '127.0.0.1', port: port);
      expect(found, isNotNull);
      expect(found!.deviceId, 'pc-pair-id');
      expect(found.deviceName, 'Desktop-Pair');

      final missing = await probe.probe(ip: '127.0.0.1', port: 1);
      expect(missing, isNull);
    });
  });
}
