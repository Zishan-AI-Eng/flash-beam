/// Compact QR pairing payload (`ip|port|pin|deviceId`) with optional URI support.
class QrPairingPayload {
  const QrPairingPayload({
    required this.ip,
    required this.port,
    required this.pin,
    required this.deviceId,
    this.deviceName,
  });

  final String ip;
  final int port;
  final String pin;
  final String deviceId;
  final String? deviceName;

  /// Encodes in compact pipe format: `ip|port|pin|deviceId` (or with `|name`).
  String encode() {
    if (deviceName != null && deviceName!.isNotEmpty) {
      return '$ip|$port|$pin|$deviceId|${Uri.encodeComponent(deviceName!)}';
    }
    return '$ip|$port|$pin|$deviceId';
  }

  /// Parses either `ip|port|pin|deviceId[|name]` or `flashbeam://pair?ip=...`.
  static QrPairingPayload? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (trimmed.startsWith('flashbeam://')) {
      final uri = Uri.tryParse(trimmed);
      if (uri == null || uri.host != 'pair') return null;
      final ip = uri.queryParameters['ip']?.trim() ?? '';
      final port = int.tryParse(uri.queryParameters['port'] ?? '');
      final pin = uri.queryParameters['pin']?.trim() ?? '';
      final deviceId = uri.queryParameters['deviceId']?.trim() ?? '';
      final name = uri.queryParameters['name']?.trim();
      if (ip.isEmpty || port == null || port <= 0 || pin.isEmpty || deviceId.isEmpty) {
        return null;
      }
      return QrPairingPayload(
        ip: ip,
        port: port,
        pin: pin,
        deviceId: deviceId,
        deviceName: name,
      );
    }

    final parts = trimmed.split('|');
    if (parts.length < 4) return null;
    final ip = parts[0].trim();
    final port = int.tryParse(parts[1].trim());
    final pin = parts[2].trim();
    final deviceId = parts[3].trim();
    if (ip.isEmpty || port == null || port <= 0 || pin.isEmpty || deviceId.isEmpty) {
      return null;
    }
    String? decodedName;
    if (parts.length >= 5 && parts[4].trim().isNotEmpty) {
      try {
        decodedName = Uri.decodeComponent(parts[4].trim());
      } catch (_) {
        decodedName = parts[4].trim();
      }
    }
    return QrPairingPayload(
      ip: ip,
      port: port,
      pin: pin,
      deviceId: deviceId,
      deviceName: decodedName,
    );
  }
}
