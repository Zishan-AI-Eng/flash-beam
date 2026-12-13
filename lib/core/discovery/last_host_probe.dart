import '../models/device_info.dart';
import '../network/flashbeam_client.dart';

/// Fast direct `/api/v1/ping` probe against the last paired PC host,
/// enabling sub-second reconnection even when an OEM hotspot filters UDP packets.
class LastHostProbe {
  LastHostProbe(this._client);

  final FlashBeamClient _client;

  Future<DeviceInfo?> probe({
    required String? ip,
    required int? port,
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    if (ip == null || ip.trim().isEmpty || port == null || port <= 0) {
      return null;
    }
    return _client.ping(host: ip.trim(), port: port, timeout: timeout);
  }
}
