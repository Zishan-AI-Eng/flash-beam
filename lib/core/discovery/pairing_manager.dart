import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/device_info.dart';

/// Pending interactive pairing request awaiting one-tap approval on Windows PC.
class PendingPairRequest {
  const PendingPairRequest({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.requestedAt,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final DateTime requestedAt;
}

typedef InteractivePairApproval = Future<bool> Function(
  PendingPairRequest request,
);

/// Manages 6-digit pairing PINs, cryptographically random session tokens,
/// and persisted trusted device records.
class PairingManager {
  PairingManager(
    this._prefs, {
    this.onApprovalRequired,
  }) : _currentPin = _generatePin() {
    _load();
  }

  static const _kTrustedDevices = 'fb_trusted_devices';
  static const _kClientTokens = 'fb_client_tokens';

  final SharedPreferences _prefs;
  InteractivePairApproval? onApprovalRequired;
  String _currentPin;
  final List<TrustedDevice> _trusted = [];

  /// Client-side map of `pcDeviceId -> issuedToken` persisted on Android.
  final Map<String, String> _clientTokens = {};

  final StreamController<List<TrustedDevice>> _trustedController =
      StreamController<List<TrustedDevice>>.broadcast();

  String get currentPin => _currentPin;
  List<TrustedDevice> get trustedDevices => List.unmodifiable(_trusted);
  Stream<List<TrustedDevice>> get trustedStream => _trustedController.stream;

  void setApprovalCallback(InteractivePairApproval? callback) {
    onApprovalRequired = callback;
  }

  String rotatePin() {
    _currentPin = _generatePin();
    return _currentPin;
  }

  bool validateToken(String? token) {
    if (token == null || token.isEmpty) return false;
    return _trusted.any((d) => d.token == token);
  }

  TrustedDevice? findByToken(String? token) {
    if (token == null || token.isEmpty) return null;
    for (final d in _trusted) {
      if (d.token == token) return d;
    }
    return null;
  }

  /// Client-side: get stored token for a previously paired PC host.
  String? tokenForHost(String pcDeviceId) => _clientTokens[pcDeviceId];

  Future<void> saveClientToken(String pcDeviceId, String token) async {
    _clientTokens[pcDeviceId] = token;
    await _prefs.setString(_kClientTokens, jsonEncode(_clientTokens));
  }

  Future<void> removeClientToken(String pcDeviceId) async {
    _clientTokens.remove(pcDeviceId);
    await _prefs.setString(_kClientTokens, jsonEncode(_clientTokens));
  }

  /// Server-side handler for `POST /api/v1/pair`.
  Future<Map<String, dynamic>?> handleIncomingPair(
    Map<String, dynamic> body, {
    required String serverDeviceId,
    required String serverDeviceName,
  }) async {
    final deviceId = (body['deviceId'] ?? '').toString().trim();
    final deviceName = (body['deviceName'] ?? 'Mobile Device').toString().trim();
    final platform = (body['platform'] ?? 'android').toString().trim();
    final pin = (body['pin'] ?? '').toString().trim();

    if (deviceId.isEmpty) return null;

    var approved = false;
    if (pin.isNotEmpty) {
      approved = pin == _currentPin;
    } else if (onApprovalRequired != null) {
      try {
        approved = await onApprovalRequired!(
          PendingPairRequest(
            deviceId: deviceId,
            deviceName: deviceName,
            platform: platform,
            requestedAt: DateTime.now(),
          ),
        ).timeout(const Duration(seconds: 45), onTimeout: () => false);
      } catch (_) {
        approved = false;
      }
    }

    if (!approved) return null;

    final token = _generateSecureToken();
    await upsertTrusted(
      TrustedDevice(
        deviceId: deviceId,
        deviceName: deviceName,
        platform: platform,
        token: token,
        trustedAt: DateTime.now(),
      ),
    );

    return {
      'token': token,
      'deviceId': serverDeviceId,
      'deviceName': serverDeviceName,
    };
  }

  Future<void> upsertTrusted(TrustedDevice device) async {
    _trusted.removeWhere((d) => d.deviceId == device.deviceId);
    _trusted.add(device);
    await _persistTrusted();
  }

  Future<void> revokeTrusted(String deviceId) async {
    _trusted.removeWhere((d) => d.deviceId == deviceId);
    await _persistTrusted();
  }

  void _load() {
    final rawTrusted = _prefs.getString(_kTrustedDevices);
    if (rawTrusted != null && rawTrusted.isNotEmpty) {
      try {
        final list = jsonDecode(rawTrusted) as List<dynamic>;
        _trusted.clear();
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            _trusted.add(TrustedDevice.fromJson(item));
          }
        }
      } catch (_) {}
    }

    final rawClientTokens = _prefs.getString(_kClientTokens);
    if (rawClientTokens != null && rawClientTokens.isNotEmpty) {
      try {
        final map = jsonDecode(rawClientTokens) as Map<String, dynamic>;
        _clientTokens.clear();
        map.forEach((k, v) {
          _clientTokens[k] = v.toString();
        });
      } catch (_) {}
    }
  }

  Future<void> _persistTrusted() async {
    await _prefs.setString(
      _kTrustedDevices,
      jsonEncode(_trusted.map((d) => d.toJson()).toList()),
    );
    if (!_trustedController.isClosed) {
      _trustedController.add(List.unmodifiable(_trusted));
    }
  }

  static String _generatePin() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  static String _generateSecureToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> dispose() async {
    await _trustedController.close();
  }
}
