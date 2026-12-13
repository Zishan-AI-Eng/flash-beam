import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/app_config.dart';

/// Helps establish direct wired USB cable transfers on Windows via ADB reverse
/// port forwarding (`adb reverse tcp:52525 tcp:52525`) when USB Debugging is enabled,
/// complementing automatic USB Tethering (`RNDIS`) detection.
class UsbBridgeService {
  static List<String> parseAdbDevicesOutput(String stdoutText) {
    final devices = <String>[];
    for (final rawLine in stdoutText.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('List of devices')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length >= 2 && parts[1] == 'device') {
        devices.add(parts[0]);
      }
    }
    return devices;
  }

  static Future<List<String>> listConnectedAdbDevices() async {
    if (kIsWeb || !Platform.isWindows) return const [];
    try {
      final res = await Process.run('adb', ['devices']);
      if (res.exitCode != 0) return const [];
      return parseAdbDevicesOutput('${res.stdout}');
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> enableAdbReverse({
    int port = AppConfig.defaultHttpPort,
  }) async {
    if (kIsWeb || !Platform.isWindows) return false;
    try {
      final res = await Process.run(
        'adb',
        ['reverse', 'tcp:$port', 'tcp:$port'],
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
