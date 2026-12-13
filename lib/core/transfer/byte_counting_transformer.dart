import 'dart:async';

/// Cooperative cancellation & pause signal shared with active network streams.
class CancellationToken {
  bool _isCancelled = false;
  bool _isPaused = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _isCancelled;
  bool get isPaused => _isPaused;
  bool get isAborted => _isCancelled || _isPaused;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    _notify();
  }

  void pause() {
    if (_isPaused) return;
    _isPaused = true;
    _notify();
  }

  void onAbort(void Function() listener) {
    if (isAborted) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void _notify() {
    for (final listener in List<void Function()>.from(_listeners)) {
      try {
        listener();
      } catch (_) {}
    }
    _listeners.clear();
  }
}

/// Exception thrown when a stream is aborted due to pause or cancellation.
class TransferAbortedException implements Exception {
  const TransferAbortedException({required this.paused});

  final bool paused;

  @override
  String toString() =>
      paused ? 'Transfer paused by user.' : 'Transfer cancelled by user.';
}

/// Zero-copy pass-through transformer that meters bytes and enforces abort signals.
class ByteCountingTransformer<T extends List<int>>
    extends StreamTransformerBase<T, List<int>> {
  ByteCountingTransformer({
    required this.onBytes,
    this.cancellationToken,
  });

  final void Function(int chunkBytes) onBytes;
  final CancellationToken? cancellationToken;

  @override
  Stream<List<int>> bind(Stream<T> stream) {
    return Stream<List<int>>.eventTransformed(
      stream,
      (sink) => _ByteCountingSink<T>(sink, onBytes, cancellationToken),
    );
  }
}

class _ByteCountingSink<T extends List<int>> implements EventSink<T> {
  _ByteCountingSink(this._sink, this._onBytes, this._token);

  final EventSink<List<int>> _sink;
  final void Function(int chunkBytes) _onBytes;
  final CancellationToken? _token;

  @override
  void add(T data) {
    final token = _token;
    if (token != null && token.isAborted) {
      _sink.addError(TransferAbortedException(paused: token.isPaused));
      _sink.close();
      return;
    }
    if (data.isNotEmpty) {
      _onBytes(data.length);
    }
    _sink.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    _sink.addError(error, stackTrace);
  }

  @override
  void close() {
    _sink.close();
  }
}
