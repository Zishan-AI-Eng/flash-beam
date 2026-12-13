import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Self-signed X.509 identity for optional encrypted LAN transfers (HTTPS/WSS).
class TlsIdentity {
  const TlsIdentity({
    required this.certPem,
    required this.privateKeyPem,
    required this.sha256Fingerprint,
  });

  final String certPem;
  final String privateKeyPem;
  final String sha256Fingerprint;

  SecurityContext toSecurityContext() {
    return SecurityContext()
      ..useCertificateChainBytes(utf8.encode(certPem))
      ..usePrivateKeyBytes(utf8.encode(privateKeyPem));
  }
}

class TlsCertificateService {
  TlsCertificateService._();

  static const _kCertPem = 'fb_tls_cert_pem';
  static const _kKeyPem = 'fb_tls_key_pem';

  /// Loads cached self-signed certificate/key or generates a 2048-bit RSA
  /// certificate inside a background Isolate.
  static Future<TlsIdentity> loadOrGenerate(SharedPreferences prefs) async {
    final existingCert = prefs.getString(_kCertPem);
    final existingKey = prefs.getString(_kKeyPem);
    if (existingCert != null &&
        existingCert.isNotEmpty &&
        existingKey != null &&
        existingKey.isNotEmpty) {
      return TlsIdentity(
        certPem: existingCert,
        privateKeyPem: existingKey,
        sha256Fingerprint: fingerprintFromPem(existingCert),
      );
    }

    final generated = await generateInIsolate();
    await prefs.setString(_kCertPem, generated.certPem);
    await prefs.setString(_kKeyPem, generated.privateKeyPem);
    return generated;
  }

  static Future<TlsIdentity> generateInIsolate() {
    return Isolate.run(() {
      final pair = CryptoUtils.generateRSAKeyPair(keySize: 2048);
      final pubKey = pair.publicKey as RSAPublicKey;
      final privKey = pair.privateKey as RSAPrivateKey;
      final csr = X509Utils.generateRsaCsrPem(
        {'CN': 'FlashBeam LAN'},
        privKey,
        pubKey,
      );
      final certPem = X509Utils.generateSelfSignedCertificate(
        privKey,
        csr,
        3650,
      );
      final privateKeyPem = CryptoUtils.encodeRSAPrivateKeyToPem(privKey);
      return TlsIdentity(
        certPem: certPem,
        privateKeyPem: privateKeyPem,
        sha256Fingerprint: fingerprintFromPem(certPem),
      );
    });
  }

  static String fingerprintFromPem(String certPem) {
    final lines = certPem
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.startsWith('-----'))
        .join();
    final der = base64Decode(lines);
    return sha256.convert(der).toString().toLowerCase();
  }

  /// Creates an [HttpClient] that pins a self-signed certificate by exact SHA-256 DER fingerprint.
  static HttpClient createPinnedHttpClient({
    required String? expectedFingerprint,
    int maxConnectionsPerHost = 6,
  }) {
    final client = HttpClient()
      ..autoUncompress = false
      ..maxConnectionsPerHost = maxConnectionsPerHost
      ..idleTimeout = const Duration(seconds: 30)
      ..connectionTimeout = const Duration(seconds: 6);
    if (expectedFingerprint != null && expectedFingerprint.isNotEmpty) {
      final normalized = expectedFingerprint.trim().toLowerCase();
      client.badCertificateCallback = (X509Certificate cert, String host, int port) {
        final actual = sha256.convert(cert.der).toString().toLowerCase();
        return actual == normalized;
      };
    }
    return client;
  }
}
