import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles Android runtime storage/notification permissions and scoped MediaStore publishing
/// into public `Downloads/FlashBeam`.
class StorageService {
  static const MethodChannel _channel = MethodChannel('com.flashbeam/storage');

  /// Requests camera (for QR) or notification (for transfer keepalive) permissions when needed.
  static Future<void> requestRecommendedPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await [
        Permission.notification,
        Permission.storage,
      ].request();
    } catch (_) {}
  }

  /// Publishes a completed Android download into public `Downloads/FlashBeam` via MediaStore.
  static Future<String> publishAndroidDownload({
    required String sourcePath,
    required String fileName,
    String relativeSubdir = '',
  }) async {
    if (kIsWeb || !Platform.isAndroid) return sourcePath;
    try {
      final result = await _channel.invokeMethod<String>(
        'saveToPublicDownloads',
        {
          'sourcePath': sourcePath,
          'fileName': fileName,
          'relativeSubdir': relativeSubdir,
        },
      );
      return (result != null && result.isNotEmpty) ? result : sourcePath;
    } catch (_) {
      return sourcePath;
    }
  }
}
