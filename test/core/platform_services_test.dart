import 'package:flutter_test/flutter_test.dart';

import 'package:flash_beam/core/platform/android_share_service.dart';
import 'package:flash_beam/core/platform/notification_service.dart';
import 'package:flash_beam/core/platform/windows_firewall_service.dart';
import 'package:flash_beam/core/platform/windows_startup_service.dart';

void main() {
  group('WindowsFirewallService', () {
    test('generates Private & Public PowerShell-safe netsh rules and UTF-16LE Base64', () {
      final cmd = WindowsFirewallService.buildNetshCommands(
        httpPort: 52525,
        udpPort: 45454,
      );
      expect(cmd, contains('*>\$null'));
      expect(cmd, isNot(contains('>nul')));
      expect(cmd, contains('protocol=TCP localport=52525 profile=private,public'));
      expect(cmd, contains('protocol=UDP localport=45454 profile=private,public'));
      expect(cmd, contains(WindowsFirewallService.tcpRuleName));
      expect(cmd, contains(WindowsFirewallService.udpRuleName));
      expect(
        WindowsFirewallService.encodePowerShellUtf16Base64('abc'),
        'YQBiAGMA',
      );
    });

    test('accurately parses netsh show rule output', () {
      const presentOutput = '''
Rule Name:                            FlashBeam Inbound TCP
----------------------------------------------------------------------
Enabled:                              Yes
Direction:                            In
Profiles:                             Private,Public
''';
      const missingOutput =
          'No rules match the specified criteria.\r\n';

      expect(
        WindowsFirewallService.parseRulePresent(
          presentOutput,
          WindowsFirewallService.tcpRuleName,
        ),
        isTrue,
      );
      expect(
        WindowsFirewallService.parseRulePresent(
          missingOutput,
          WindowsFirewallService.tcpRuleName,
        ),
        isFalse,
      );
    });
  });

  group('AndroidSharePayload', () {
    test('parses shared file paths and shared text from channel map', () {
      final filesOnly = AndroidSharePayload.fromChannelMap({
        'files': ['/data/user/0/cache/shared/photo.jpg', ''],
        'text': '   ',
      });
      expect(filesOnly, isNotNull);
      expect(filesOnly!.filePaths, ['/data/user/0/cache/shared/photo.jpg']);
      expect(filesOnly.sharedText, isNull);

      final textOnly = AndroidSharePayload.fromChannelMap({
        'files': <String>[],
        'text': 'https://example.com',
      });
      expect(textOnly, isNotNull);
      expect(textOnly!.sharedText, 'https://example.com');

      expect(
        AndroidSharePayload.fromChannelMap({'files': <String>[], 'text': ''}),
        isNull,
      );
    });
  });

  group('WindowsStartupService & NotificationService', () {
    test('builds minimized startup registry value and parses reg query output',
        () {
      expect(
        WindowsStartupService.buildRegValue(r'C:\Apps\FlashBeam\flash_beam.exe'),
        '"C:\\Apps\\FlashBeam\\flash_beam.exe" --minimized',
      );
      expect(
        WindowsStartupService.parseRegQueryEnabled(
          'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run\n    FlashBeam    REG_SZ    "C:\\flash_beam.exe" --minimized',
        ),
        isTrue,
      );
      expect(
        WindowsStartupService.parseRegQueryEnabled(
          'ERROR: The system was unable to find the specified registry key or value.',
        ),
        isFalse,
      );
      expect(
        NotificationService.escapeXml('A & B <test>'),
        'A &amp; B &lt;test&gt;',
      );
    });
  });
}
