import 'dart:async';
import 'dart:io';

import '../models/ws_message.dart';
import 'tls_certificate_service.dart';

enum WsConnectionState { disconnected, connecting, connected }

/// Mobile-side persistent WebSocket client with automatic exponential-backoff reconnect.
class WsClient {
  WsClient({
    required this.deviceId,
    required this.deviceName,
  });

  final String deviceId;
  String deviceName;

  WebSocket? _socket;
  HttpClient? _customHttpClient;
  String? _host;
  int? _port;
  String? _token;
  bool _useTls = false;
  String? _tlsFingerprint;
  bool _shouldReconnect = false;
  int _backoffSeconds = 1;
  Timer? _reconnectTimer;
  WsConnectionState _state = WsConnectionState.disconnected;

  final StreamController<WsConnectionState> _stateController =
      StreamController<WsConnectionState>.broadcast();
  final StreamController<OutgoingBatchOffer> _offersController =
      StreamController<OutgoingBatchOffer>.broadcast();
  final StreamController<ClipboardEntry> _clipboardController =
      StreamController<ClipboardEntry>.broadcast();

  WsConnectionState get state => _state;
  Stream<WsConnectionState> get stateStream => _stateController.stream;
  Stream<OutgoingBatchOffer> get outgoingOffers => _offersController.stream;
  Stream<ClipboardEntry> get clipboardStream => _clipboardController.stream;

  Future<void> connect({
    required String host,
    required int port,
    required String token,
    bool useTls = false,
    String? tlsFingerprint,
  }) async {
    _host = host;
    _port = port;
    _token = token;
    _useTls = useTls;
    _tlsFingerprint = tlsFingerprint;
    _shouldReconnect = true;
    _backoffSeconds = 1;
    _reconnectTimer?.cancel();
    await _openSocket();
  }

  Future<void> _openSocket() async {
    final host = _host;
    final port = _port;
    final token = _token;
    if (!_shouldReconnect || host == null || port == null || token == null) {
      return;
    }

    await _closeCurrentSocket();
    _setState(WsConnectionState.connecting);

    try {
      final scheme = _useTls ? 'wss' : 'ws';
      final url =
          '$scheme://$host:$port/api/v1/ws?token=${Uri.encodeQueryComponent(token)}';
      if (_useTls) {
        _customHttpClient?.close(force: true);
        _customHttpClient = TlsCertificateService.createPinnedHttpClient(
          expectedFingerprint: _tlsFingerprint,
        );
      }
      final socket = await WebSocket.connect(
        url,
        customClient: _useTls ? _customHttpClient : null,
      ).timeout(
        const Duration(seconds: 6),
      );
      if (!_shouldReconnect) {
        await socket.close();
        return;
      }
      _socket = socket;
      socket.pingInterval = const Duration(seconds: 15);
      _backoffSeconds = 1;
      _setState(WsConnectionState.connected);

      socket.add(
        WsMessage(
          type: WsMessageType.hello,
          payload: {
            'deviceId': deviceId,
            'deviceName': deviceName,
            'platform': Platform.operatingSystem,
          },
        ).encode(),
      );

      socket.listen(
        _handleFrame,
        onDone: _handleDisconnect,
        onError: (_) => _handleDisconnect(),
        cancelOnError: true,
      );
    } catch (_) {
      _handleDisconnect();
    }
  }

  void _handleFrame(dynamic data) {
    final msg = WsMessage.tryDecode(data);
    if (msg == null) return;

    switch (msg.type) {
      case WsMessageType.outgoingOffer:
        final batch = OutgoingBatchOffer.fromJson(msg.payload);
        if (batch.files.isNotEmpty && !_offersController.isClosed) {
          _offersController.add(batch);
        }
        break;
      case WsMessageType.clipboardSync:
        final text = (msg.payload['text'] ?? '').toString();
        if (text.isEmpty) break;
        final sender = (msg.payload['sourceDeviceName'] ?? 'Windows PC')
            .toString();
        if (!_clipboardController.isClosed) {
          _clipboardController.add(
            ClipboardEntry(
              id: msg.id,
              text: text,
              sourceDeviceName: sender,
              isFromSelf: false,
              timestamp: DateTime.fromMillisecondsSinceEpoch(msg.timestamp),
            ),
          );
        }
        break;
      case WsMessageType.ping:
        send(WsMessage(type: WsMessageType.pong, payload: const {}));
        break;
      default:
        break;
    }
  }

  void _handleDisconnect() {
    _socket = null;
    _setState(WsConnectionState.disconnected);
    if (!_shouldReconnect) return;
    _reconnectTimer?.cancel();
    final delay = _backoffSeconds;
    _backoffSeconds = (_backoffSeconds * 2).clamp(1, 10);
    _reconnectTimer = Timer(Duration(seconds: delay), _openSocket);
  }

  bool send(WsMessage message) {
    final socket = _socket;
    if (socket == null || _state != WsConnectionState.connected) return false;
    try {
      socket.add(message.encode());
      return true;
    } catch (_) {
      return false;
    }
  }

  bool sendClipboard(String text) {
    return send(
      WsMessage(
        type: WsMessageType.clipboardSync,
        payload: {
          'text': text,
          'sourceDeviceName': deviceName,
        },
      ),
    );
  }

  bool sendOfferResponse({
    required String batchId,
    required bool accepted,
  }) {
    return send(
      WsMessage(
        type: WsMessageType.offerResponse,
        payload: {
          'batchId': batchId,
          'accepted': accepted,
        },
      ),
    );
  }

  Future<void> disconnect() async {
    _shouldReconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeCurrentSocket();
    _setState(WsConnectionState.disconnected);
  }

  Future<void> _closeCurrentSocket() async {
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      try {
        await socket.close();
      } catch (_) {}
    }
    _customHttpClient?.close(force: true);
    _customHttpClient = null;
  }

  void _setState(WsConnectionState next) {
    if (_state == next) return;
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  Future<void> dispose() async {
    await disconnect();
    await _stateController.close();
    await _offersController.close();
    await _clipboardController.close();
  }
}
