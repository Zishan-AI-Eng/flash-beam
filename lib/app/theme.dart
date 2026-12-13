import 'package:material_ui/material_ui.dart';

class FlashBeamTheme {
  FlashBeamTheme._();

  static const Color _darkBg = Color(0xFF0B0F17);
  static const Color _darkSurface = Color(0xFF131A26);
  static const Color _darkCard = Color(0xFF192232);
  static const Color accentCyan = Color(0xFF00E5FF);
  static const Color accentEmerald = Color(0xFF22C55E);
  static const Color accentAmber = Color(0xFFF59E0B);

  static const TextStyle tabularDigits = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: accentCyan,
      brightness: Brightness.dark,
      surface: _darkSurface,
    ).copyWith(
      primary: accentCyan,
      onPrimary: const Color(0xFF002028),
      secondary: accentEmerald,
      tertiary: accentAmber,
      surfaceContainerLowest: _darkBg,
      surfaceContainerLow: _darkSurface,
      surfaceContainer: _darkCard,
      surfaceContainerHigh: const Color(0xFF202B3F),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: _darkBg,
      cardTheme: CardThemeData(
        color: _darkCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: _darkBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: _darkSurface,
        indicatorColor: accentCyan.withValues(alpha: 0.16),
      ),
    );
  }

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF008394),
      brightness: Brightness.light,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.black.withValues(alpha: 0.08)),
        ),
      ),
    );
  }
}

/// Formats raw byte counts cleanly (e.g., `428.5 MB`, `1.84 GB`).
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Formats bytes/sec throughput cleanly (e.g., `84.6 MB/s`).
String formatSpeed(double bytesPerSec) {
  if (bytesPerSec <= 0) return '0.0 MB/s';
  if (bytesPerSec < 1024 * 1024) {
    return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
  }
  return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
}

/// Formats remaining seconds into human ETA (e.g., `1m 14s`).
String formatEta(int seconds) {
  if (seconds <= 0) return '--';
  if (seconds < 60) return '${seconds}s';
  final m = seconds ~/ 60;
  final s = seconds % 60;
  if (m < 60) return '${m}m ${s}s';
  final h = m ~/ 60;
  final remM = m % 60;
  return '${h}h ${remM}m';
}
