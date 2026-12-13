import 'dart:io';

import 'package:flutter/foundation.dart';

/// Manages Windows user-level auto-start via `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`
/// without requiring administrator elevation.
class WindowsStartupService {
  static const String runKeyPath =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String valueName = 'FlashBeam';

  static String buildRegValue(String executablePath) {
    return '"$executablePath" --minimized';
  }

  static bool parseRegQueryEnabled(String stdoutText) {
    final lower = stdoutText.toLowerCase();
    return lower.contains(valueName.toLowerCase()) && lower.contains('reg_sz');
  }

  static Future<bool> isEnabled() async {
    if (kIsWeb || !Platform.isWindows) return false;
    try {
      final res = await Process.run(
        'reg',
        ['query', runKeyPath, '/v', valueName],
      );
      if (res.exitCode != 0) return false;
      return parseRegQueryEnabled('${res.stdout}');
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setEnabled(bool enabled) async {
    if (kIsWeb || !Platform.isWindows) return false;
    try {
      if (enabled) {
        final exePath = Platform.resolvedExecutable;
        final res = await Process.run(
          'reg',
          [
            'add',
            runKeyPath,
            '/v',
            valueName,
            '/t',
            'REG_SZ',
            '/d',
            buildRegValue(exePath),
            '/f',
          ],
        );
        return res.exitCode == 0;
      } else {
        final res = await Process.run(
          'reg',
          ['delete', runKeyPath, '/v', valueName, '/f'],
        );
        return res.exitCode == 0;
      }
    } catch (_) {
      return false;
    }
  }
}
