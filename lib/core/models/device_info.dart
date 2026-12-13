/// Represents a discovered or connected FlashBeam peer on the local hotspot.
class DeviceInfo {
  const DeviceInfo({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.ip,
    required this.port,
    required this.version,
    this.lastSeen,
    this.isTrusted = false,
    this.token,
    this.useTls = false,
    this.tlsFingerprint,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final String ip;
  final int port;
  final String version;
  final DateTime? lastSeen;
  final bool isTrusted;
  final String? token;
  final bool useTls;
  final String? tlsFingerprint;

  DeviceInfo copyWith({
    String? deviceId,
    String? deviceName,
    String? platform,
    String? ip,
    int? port,
    String? version,
    DateTime? lastSeen,
    bool? isTrusted,
    String? token,
    bool? useTls,
    String? tlsFingerprint,
  }) {
    return DeviceInfo(
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      platform: platform ?? this.platform,
      ip: ip ?? this.ip,
      port: port ?? this.port,
      version: version ?? this.version,
      lastSeen: lastSeen ?? this.lastSeen,
      isTrusted: isTrusted ?? this.isTrusted,
      token: token ?? this.token,
      useTls: useTls ?? this.useTls,
      tlsFingerprint: tlsFingerprint ?? this.tlsFingerprint,
    );
  }

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'ip': ip,
        'port': port,
        'version': version,
        'tls': useTls,
        if (tlsFingerprint != null) 'tlsFingerprint': tlsFingerprint,
      };

  factory DeviceInfo.fromJson(
    Map<String, dynamic> json, {
    String? fallbackIp,
  }) {
    return DeviceInfo(
      deviceId: (json['deviceId'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? 'FlashBeam PC').toString(),
      platform: (json['platform'] ?? 'windows').toString(),
      ip: (json['ip'] ?? fallbackIp ?? '').toString(),
      port: (json['port'] is int)
          ? json['port'] as int
          : int.tryParse('${json['port'] ?? 52525}') ?? 52525,
      version: (json['version'] ?? '1.1.0').toString(),
      lastSeen: DateTime.now(),
      useTls: json['tls'] as bool? ?? false,
      tlsFingerprint: json['tlsFingerprint']?.toString(),
    );
  }
}

/// Persisted trust record for a paired client device and its session token.
class TrustedDevice {
  const TrustedDevice({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.token,
    required this.trustedAt,
  });

  final String deviceId;
  final String deviceName;
  final String platform;
  final String token;
  final DateTime trustedAt;

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'token': token,
        'trustedAt': trustedAt.toIso8601String(),
      };

  factory TrustedDevice.fromJson(Map<String, dynamic> json) {
    return TrustedDevice(
      deviceId: (json['deviceId'] ?? '').toString(),
      deviceName: (json['deviceName'] ?? 'Unknown Device').toString(),
      platform: (json['platform'] ?? 'android').toString(),
      token: (json['token'] ?? '').toString(),
      trustedAt: DateTime.tryParse((json['trustedAt'] ?? '').toString()) ??
          DateTime.now(),
    );
  }
}
