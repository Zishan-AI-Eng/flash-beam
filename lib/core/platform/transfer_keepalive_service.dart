import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps screen/CPU/Wi-Fi awake during active transfers so Android does not throttle sockets.
class TransferKeepaliveService {
  static const MethodChannel _channel = MethodChannel('com.flashbeam/keepalive');

  static Future<void> setActive(bool active) async {
    if (kIsWeb) return;
    try {
      if (active) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (_) {}

    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>(
          active ? 'startService' : 'stopService',
        );
      } catch (_) {}
    }
  }
}
