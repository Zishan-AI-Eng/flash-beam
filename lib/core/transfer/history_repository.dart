import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/transfer_models.dart';

/// Persists chronological transfer history entries locally (capped at 200 items).
class HistoryRepository {
  HistoryRepository(this._prefs);

  static const _kHistoryKey = 'fb_transfer_history';
  static const int maxEntries = 200;

  final SharedPreferences _prefs;

  List<TransferHistoryEntry> load() {
    final raw = _prefs.getString(_kHistoryKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(TransferHistoryEntry.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<TransferHistoryEntry> entries) async {
    final trimmed = entries.take(maxEntries).toList();
    await _prefs.setString(
      _kHistoryKey,
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }
}
