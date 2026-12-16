import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../config/app_config.dart';
import '../models/device_info.dart';
import 'network_interface_resolver.dart';

/// Broadcasts compact JSON discovery beacons every 1.5s on UDP port 45454
/// to BOTH subnet-directed broadcast (e.g. 192.168.43.255) and 255.255.255.255.
class UdpDiscoveryBroadcaster {
  UdpDiscoveryBroadcaster({
    required this.deviceId,
    required this.deviceName,
    required this.httpPort,
    this.udpPort = AppConfig.udpDiscoveryPort,
    this.preferredAdapterIp,
    this.useTls = false,
    this.tlsFingerprint,
    this.onPrimaryIpChanged,
  });

  final String deviceId;
  String deviceName;
  int httpPort;
  final int udpPort;
  String? preferredAdapterIp;
  bool useTls;
  String? tlsFingerprint;
  void Function(String ip)? onPrimaryIpChanged;

  RawDatagramSocket? _socket;
  Timer? _timer;
  String? _lastPrimaryIp;

  String? get primaryIp => _lastPrimaryIp;
  bool get isRunning => _timer != null;

  Future<void> start() async {
    if (_timer != null) return;
    _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      0,
      reuseAddress: true,
    );
    _socket!.broadcastEnabled = true;

    await _broadcastOnce();
    _timer = Timer.periodic(AppConfig.udpBeaconInterval, (_) {
      _broadcastOnce();
    });
  }

  Future<void> _broadcastOnce() async {
    final socket = _socket;
    if (socket == null) return;
    try {
      final candidates = await NetworkInterfaceResolver.resolveInterfaces(
        preferredAdapterIp: preferredAdapterIp,
      );
      final usable = candidates.where((c) => !c.isVirtual).toList();
      final primary =
          usable.isNotEmpty ? usable.first : (candidates.isNotEmpty ? candidates.first : null);
      if (primary == null) return;
      if (_lastPrimaryIp != primary.ip) {
        _lastPrimaryIp = primary.ip;
        onPrimaryIpChanged?.call(primary.ip);
      }

      final payload = utf8.encode(
        jsonEncode({
          'app': AppConfig.appName,
          'version': AppConfig.appVersion,
          'deviceId': deviceId,
          'deviceName': deviceName,
          'platform': Platform.operatingSystem,
          'ip': primary.ip,
          'port': httpPort,
          'tls': useTls,
          if (tlsFingerprint != null) 'tlsFingerprint': tlsFingerprint,
        }),
      );

      final targets = <String>{
        primary.broadcastIp,
        '255.255.255.255',
      };
      for (final candidate in usable.take(3)) {
        targets.add(candidate.broadcastIp);
      }

      for (final targetIp in targets) {
        try {
          socket.send(payload, InternetAddress(targetIp), udpPort);
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
  }
}

/// Listens on UDP port 45454 for PC beacons and maintains an active peer list with 6s TTL.
class UdpDiscoveryListener {
  UdpDiscoveryListener({
    required this.selfDeviceId,
    this.udpPort = AppConfig.udpDiscoveryPort,
  });

  final String selfDeviceId;
  final int udpPort;

  RawDatagramSocket? _socket;
  Timer? _pruneTimer;
  final Map<String, DeviceInfo> _peers = {};
  final StreamController<List<DeviceInfo>> _peersController =
      StreamController<List<DeviceInfo>>.broadcast();

  Stream<List<DeviceInfo>> get peersStream => _peersController.stream;
  List<DeviceInfo> get currentPeers => List.unmodifiable(_peers.values);

  Future<void> start() async {
    if (_socket != null) return;
    _socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      udpPort,
      reuseAddress: true,
    );
    _socket!.broadcastEnabled = true;
    _socket!.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = _socket?.receive();
      if (datagram == null) return;
      _handleDatagram(datagram);
    });

    _pruneTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      final now = DateTime.now();
      final before = _peers.length;
      _peers.removeWhere((_, peer) {
        final seen = peer.lastSeen;
        return seen == null ||
            now.difference(seen) > AppConfig.peerExpiryDuration;
      });
      if (_peers.length != before) {
        _emit();
      }
    });
  }

  void _handleDatagram(Datagram datagram) {
    try {
      final decoded = jsonDecode(utf8.decode(datagram.data));
      if (decoded is! Map<String, dynamic>) return;
      if (decoded['app'] != AppConfig.appName) return;

      final peer = DeviceInfo.fromJson(
        decoded,
        fallbackIp: datagram.address.address,
      );
      if (peer.deviceId.isEmpty || peer.deviceId == selfDeviceId) return;

      _peers[peer.deviceId] = peer.copyWith(lastSeen: DateTime.now());
      _emit();
    } catch (_) {}
  }

  void _emit() {
    if (!_peersController.isClosed) {
      _peersController.add(List.unmodifiable(_peers.values));
    }
  }

  Future<void> stop() async {
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _socket?.close();
    _socket = null;
  }

  Future<void> dispose() async {
    await stop();
    await _peersController.close();
  }
}
