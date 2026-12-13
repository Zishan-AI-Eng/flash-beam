import 'dart:async';

import 'package:flutter/services.dart';

/// Polls system clipboard when auto-sync is enabled, suppressing echo loops
/// for text that just arrived from the remote peer.
class ClipboardWatcher {
  ClipboardWatcher({
    required this.onLocalClipboardChanged,
    this.pollInterval = const Duration(milliseconds: 1500),
    this.maxLengthChars = 32768,
    Future<String?> Function()? readClipboard,
  }) : _readClipboard = readClipboard ?? _defaultReadClipboard;

  final void Function(String text) onLocalClipboardChanged;
  final Duration pollInterval;
  final int maxLengthChars;
  final Future<String?> Function() _readClipboard;

  Timer? _timer;
  String? _lastKnownText;
  String? _suppressedRemoteText;
  bool _enabled = false;

  bool get isEnabled => _enabled;

  /// Records text received from peer so the next poll does not echo it back.
  void recordRemoteClipboard(String text) {
    final trimmed = text.trim();
    _suppressedRemoteText = trimmed;
    _lastKnownText = trimmed;
  }

  /// Evaluates a single clipboard snapshot (unit-testable without timers).
  void evaluateSnapshot(String? rawText) {
    if (!_enabled || rawText == null) return;
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || trimmed.length > maxLengthChars) return;
    if (trimmed == _suppressedRemoteText) {
      _suppressedRemoteText = null;
      _lastKnownText = trimmed;
      return;
    }
    if (trimmed == _lastKnownText) return;
    _lastKnownText = trimmed;
    onLocalClipboardChanged(trimmed);
  }

  Future<void> setEnabled(bool enabled) async {
    if (_enabled == enabled) return;
    _enabled = enabled;
    _timer?.cancel();
    _timer = null;
    if (!enabled) return;

    // Seed baseline so enabling auto-sync doesn't immediately blast old clipboard text.
    try {
      final initial = await _readClipboard();
      _lastKnownText = initial?.trim();
    } catch (_) {}

    _timer = Timer.periodic(pollInterval, (_) async {
      if (!_enabled) return;
      try {
        final current = await _readClipboard();
        evaluateSnapshot(current);
      } catch (_) {}
    });
  }

  Future<void> dispose() async {
    _enabled = false;
    _timer?.cancel();
    _timer = null;
  }

  static Future<String?> _defaultReadClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }
}
