import 'dart:io';

import 'package:flutter/foundation.dart';

/// Fires non-blocking native completion toast notifications on Windows 10/11.
class NotificationService {
  NotificationService._();

  static String escapeXml(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static Future<void> showBatchCompletedToast({
    required int fileCount,
    required String totalSizeFormatted,
  }) async {
    if (kIsWeb || !Platform.isWindows || fileCount <= 0) return;

    final title = escapeXml('FlashBeam Transfer Complete');
    final body = escapeXml(
      '$fileCount file${fileCount == 1 ? '' : 's'} ($totalSizeFormatted) transferred cleanly.',
    );

    final psScript = '''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > \$null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] > \$null
\$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
\$xml.LoadXml('<toast><visual><binding template="ToastGeneric"><text>$title</text><text>$body</text></binding></visual></toast>')
\$toast = New-Object Windows.UI.Notifications.ToastNotification \$xml
\$notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\\WindowsPowerShell\\v1.0\\powershell.exe')
\$notifier.Show(\$toast)
''';

    try {
      await Process.start(
        'powershell',
        ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', psScript],
      );
    } catch (_) {}
  }
}
