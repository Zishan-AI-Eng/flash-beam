import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Payload pushed from Android `ACTION_SEND` / `ACTION_SEND_MULTIPLE` Share intents.
class AndroidSharePayload {
  const AndroidSharePayload({
    this.filePaths = const [],
    this.sharedText,
  });

  final List<String> filePaths;
  final String? sharedText;

  bool get isEmpty => filePaths.isEmpty && (sharedText == null || sharedText!.isEmpty);

  static AndroidSharePayload? fromChannelMap(dynamic raw) {
    if (raw is! Map) return null;
    final rawFiles = raw['files'];
    final files = rawFiles is List
        ? rawFiles.map((e) => e.toString()).where((p) => p.isNotEmpty).toList()
        : const <String>[];
    final text = raw['text']?.toString().trim();
    final payload = AndroidSharePayload(
      filePaths: files,
      sharedText: (text != null && text.isNotEmpty) ? text : null,
    );
    return payload.isEmpty ? null : payload;
  }
}

/// Bridges Android native Share Sheet (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`) into Dart.
class AndroidShareService {
  static const MethodChannel _channel = MethodChannel('com.flashbeam/share_intent');

  final StreamController<AndroidSharePayload> _controller =
      StreamController<AndroidSharePayload>.broadcast();
  bool _initialized = false;

  Stream<AndroidSharePayload> get stream => _controller.stream;

  Future<void> init() async {
    if (kIsWeb || !Platform.isAndroid || _initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedData') {
        final payload = AndroidSharePayload.fromChannelMap(call.arguments);
        if (payload != null && !_controller.isClosed) {
          _controller.add(payload);
        }
      }
    });

    try {
      final initial = await _channel.invokeMethod<dynamic>('getPendingSharedData');
      final payload = AndroidSharePayload.fromChannelMap(initial);
      if (payload != null && !_controller.isClosed) {
        _controller.add(payload);
      }
    } catch (_) {}
  }

  Future<void> dispose() async {
    await _controller.close();
  }
}
