import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Descriptor for a recent Android gallery photo or video shown in the quick-send strip.
class RecentMediaItem {
  const RecentMediaItem({
    required this.uri,
    required this.name,
    required this.sizeBytes,
    required this.isVideo,
    this.thumbnailBytes,
  });

  final String uri;
  final String name;
  final int sizeBytes;
  final bool isVideo;
  final Uint8List? thumbnailBytes;

  static RecentMediaItem? fromMap(dynamic raw) {
    if (raw is! Map) return null;
    final uri = (raw['uri'] ?? '').toString();
    if (uri.isEmpty) return null;
    final b64 = (raw['thumbnailBase64'] ?? '').toString();
    Uint8List? thumb;
    if (b64.isNotEmpty) {
      try {
        thumb = base64Decode(b64);
      } catch (_) {}
    }
    return RecentMediaItem(
      uri: uri,
      name: (raw['name'] ?? 'media').toString(),
      sizeBytes: (raw['size'] as num?)?.toInt() ?? 0,
      isVideo: raw['isVideo'] as bool? ?? false,
      thumbnailBytes: thumb,
    );
  }
}

/// Bridges Android `MediaStore` recent photos/videos into Dart without loading full files into RAM.
class AndroidMediaService {
  static const MethodChannel _channel = MethodChannel('com.flashbeam/media');

  static Future<bool> requestPermission() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      final statuses = await [
        Permission.photos,
        Permission.videos,
        Permission.storage,
      ].request();
      return (statuses[Permission.photos]?.isGranted ?? false) ||
          (statuses[Permission.videos]?.isGranted ?? false) ||
          (statuses[Permission.storage]?.isGranted ?? false);
    } catch (_) {
      return false;
    }
  }

  static Future<List<RecentMediaItem>> fetchRecentMedia({
    int limit = 15,
  }) async {
    if (kIsWeb || !Platform.isAndroid) return const [];
    try {
      final rawList = await _channel.invokeMethod<List<dynamic>>(
        'getRecentMedia',
        {'limit': limit},
      );
      if (rawList == null) return const [];
      return rawList
          .map(RecentMediaItem.fromMap)
          .whereType<RecentMediaItem>()
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> resolveUrisToFiles(List<String> uris) async {
    if (kIsWeb || !Platform.isAndroid || uris.isEmpty) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'resolveMediaUris',
        {'uris': uris},
      );
      if (raw == null) return const [];
      return raw.map((e) => e.toString()).where((p) => p.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }
}
