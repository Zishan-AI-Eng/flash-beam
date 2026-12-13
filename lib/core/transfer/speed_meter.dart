import 'dart:collection';

import '../config/app_config.dart';

class _SpeedSample {
  const _SpeedSample(this.timestampMs, this.totalBytes);

  final int timestampMs;
  final int totalBytes;
}

/// Computes rolling real-time throughput, overall average speed, ETA,
/// 120 ms throttled UI emissions, and 5 GHz hotspot advisory checks.
class SpeedMeter {
  SpeedMeter({
    required this.totalBytes,
    int initialBytes = 0,
    this.throttleMs = AppConfig.progressThrottleMs,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _initialBytes = initialBytes,
        _transferredBytes = initialBytes {
    final now = _clock();
    _startMs = now.millisecondsSinceEpoch;
    _lastEmitMs = 0;
    _samples.add(_SpeedSample(_startMs, initialBytes));
  }

  final int totalBytes;
  final int throttleMs;
  final DateTime Function() _clock;
  final int _initialBytes;

  late final int _startMs;
  int _lastEmitMs = 0;
  int _transferredBytes;
  double _ewmaSpeedBps = 0;
  final Queue<_SpeedSample> _samples = Queue<_SpeedSample>();

  int get transferredBytes => _transferredBytes;

  void addBytes(int bytes) {
    if (bytes <= 0) return;
    _transferredBytes += bytes;
    final nowMs = _clock().millisecondsSinceEpoch;
    _samples.add(_SpeedSample(nowMs, _transferredBytes));

    // Keep a 2-second rolling window for responsive instant MB/s telemetry.
    const windowMs = 2000;
    while (_samples.length > 2 && nowMs - _samples.first.timestampMs > windowMs) {
      _samples.removeFirst();
    }

    final first = _samples.first;
    final dtMs = nowMs - first.timestampMs;
    if (dtMs >= 100) {
      final instantBps =
          ((_transferredBytes - first.totalBytes) * 1000.0) / dtMs;
      _ewmaSpeedBps = _ewmaSpeedBps <= 0
          ? instantBps
          : (_ewmaSpeedBps * 0.45) + (instantBps * 0.55);
    }
  }

  /// Returns true at most once per [throttleMs] (or when [force] is set).
  bool shouldEmit({bool force = false}) {
    final nowMs = _clock().millisecondsSinceEpoch;
    if (force || _lastEmitMs == 0 || (nowMs - _lastEmitMs) >= throttleMs) {
      _lastEmitMs = nowMs;
      return true;
    }
    return false;
  }

  double get currentSpeedBps {
    final nowMs = _clock().millisecondsSinceEpoch;
    if (_ewmaSpeedBps > 0) return _ewmaSpeedBps;
    final elapsedMs = (nowMs - _startMs).clamp(1, 1 << 30);
    return ((_transferredBytes - _initialBytes) * 1000.0) / elapsedMs;
  }

  double get averageSpeedBps {
    final nowMs = _clock().millisecondsSinceEpoch;
    final elapsedMs = (nowMs - _startMs).clamp(1, 1 << 30);
    return ((_transferredBytes - _initialBytes) * 1000.0) / elapsedMs;
  }

  int get etaSeconds {
    final remaining = totalBytes - _transferredBytes;
    if (remaining <= 0) return 0;
    final speed = currentSpeedBps;
    if (speed <= 1) return 0;
    return (remaining / speed).ceil();
  }

  /// Suggests switching the mobile hotspot to 5 GHz if a large transfer (>50 MB)
  /// sustains below 12 MB/s after at least 5 seconds and 10 MB transferred.
  bool get shouldShowFiveGhzHint {
    if (totalBytes <= AppConfig.fiveGhzAdvisoryFileSizeBytes) return false;
    final elapsedMs = _clock().millisecondsSinceEpoch - _startMs;
    if (elapsedMs < 5000) return false;
    final sessionBytes = _transferredBytes - _initialBytes;
    if (sessionBytes < 10 * 1024 * 1024) return false;
    return currentSpeedBps < AppConfig.fiveGhzAdvisoryMinSpeedBytesPerSec;
  }
}
