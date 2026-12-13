import 'dart:async';
import 'dart:io';

import 'package:uuid/uuid.dart';

import '../models/ws_message.dart';

/// Represents an authenticated Android mobile peer connected over `/api/v1/ws`.
class ConnectedPeer {
  ConnectedPeer({
    required this.connectionId,
    required this.socket,
    this.deviceId = '',
    this.deviceName = 'Android Phone',
  });

  final String connectionId;
  final WebSocket socket;
  String deviceId;
  String deviceName;
}

/// PC-side persistent WebSocket hub managing connected Android clients,
/// pushing PC -> Mobile file offers, and relaying 2-way clipboard frames.
class WebSocketHub {
  final Map<String, ConnectedPeer> _peers = {};
  final StreamController<List<ConnectedPeer>> _peersController =
      StreamController<List<ConnectedPeer>>.broadcast();
  final StreamController<ClipboardEntry> _clipboardController =
      StreamController<ClipboardEntry>.broadcast();
  final StreamController<Map<String, dynamic>> _offerResponseController =
      StreamController<Map<String, dynamic>>.broadcast();

  Stream<List<ConnectedPeer>> get peersStream => _peersController.stream;
  Stream<ClipboardEntry> get clipboardStream => _clipboardController.stream;
  Stream<Map<String, dynamic>> get offerResponses =>
      _offerResponseController.stream;
  List<ConnectedPeer> get connectedPeers => List.unmodifiable(_peers.values);

  Future<void> handleUpgrade(
    HttpRequest request, {
    required String serverDeviceId,
    required String serverDeviceName,
  }) async {
    final socket = await WebSocketTransformer.upgrade(request);
    socket.pingInterval = const Duration(seconds: 15);

    final connId = const Uuid().v4();
    final peer = ConnectedPeer(connectionId: connId, socket: socket);
    _peers[connId] = peer;
    _emitPeers();

    // Send server identity immediately on connect.
    socket.add(
      WsMessage(
        type: WsMessageType.hello,
        payload: {
          'deviceId': serverDeviceId,
          'deviceName': serverDeviceName,
          'platform': Platform.operatingSystem,
        },
      ).encode(),
    );

    socket.listen(
      (data) => _onFrame(peer, data),
      onDone: () {
        _peers.remove(connId);
        _emitPeers();
      },
      onError: (_) {
        _peers.remove(connId);
        _emitPeers();
      },
      cancelOnError: true,
    );
  }

  void _onFrame(ConnectedPeer peer, dynamic data) {
    final msg = WsMessage.tryDecode(data);
    if (msg == null) return;

    switch (msg.type) {
      case WsMessageType.hello:
        final id = (msg.payload['deviceId'] ?? '').toString();
        final name = (msg.payload['deviceName'] ?? '').toString();
        if (id.isNotEmpty) peer.deviceId = id;
        if (name.isNotEmpty) peer.deviceName = name;
        _emitPeers();
        break;
      case WsMessageType.clipboardSync:
        final text = (msg.payload['text'] ?? '').toString();
        if (text.isEmpty) break;
        final sender = (msg.payload['sourceDeviceName'] ?? peer.deviceName)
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
      case WsMessageType.offerResponse:
        if (!_offerResponseController.isClosed) {
          _offerResponseController.add(msg.payload);
        }
        break;
      case WsMessageType.ping:
        peer.socket.add(
          WsMessage(type: WsMessageType.pong, payload: const {}).encode(),
        );
        break;
      default:
        break;
    }
  }

  void broadcastOutgoingOffer(OutgoingBatchOffer batch) {
    _broadcast(
      WsMessage(
        type: WsMessageType.outgoingOffer,
        payload: batch.toJson(),
      ),
    );
  }

  void broadcastClipboard({
    required String text,
    required String sourceDeviceName,
  }) {
    _broadcast(
      WsMessage(
        type: WsMessageType.clipboardSync,
        payload: {
          'text': text,
          'sourceDeviceName': sourceDeviceName,
        },
      ),
    );
  }

  void _broadcast(WsMessage message) {
    final encoded = message.encode();
    final dead = <String>[];
    for (final entry in _peers.entries) {
      try {
        entry.value.socket.add(encoded);
      } catch (_) {
        dead.add(entry.key);
      }
    }
    if (dead.isNotEmpty) {
      for (final id in dead) {
        _peers.remove(id);
      }
      _emitPeers();
    }
  }

  void _emitPeers() {
    if (!_peersController.isClosed) {
      _peersController.add(List.unmodifiable(_peers.values));
    }
  }

  Future<void> dispose() async {
    final peers = _peers.values.toList();
    _peers.clear();
    for (final peer in peers) {
      try {
        await peer.socket.close();
      } catch (_) {}
    }
    await _peersController.close();
    await _clipboardController.close();
    await _offerResponseController.close();
  }
}
