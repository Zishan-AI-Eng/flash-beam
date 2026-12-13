import 'dart:convert';

import 'package:uuid/uuid.dart';

class WsMessageType {
  WsMessageType._();

  static const String hello = 'hello';
  static const String outgoingOffer = 'outgoing_offer';
  static const String offerResponse = 'offer_response';
  static const String clipboardSync = 'clipboard_sync';
  static const String transferCancel = 'transfer_cancel';
  static const String ping = 'ping';
  static const String pong = 'pong';
}

/// JSON envelope exchanged over `/api/v1/ws`.
class WsMessage {
  WsMessage({
    required this.type,
    required this.payload,
    String? id,
    int? timestamp,
  })  : id = id ?? const Uuid().v4(),
        timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  final String type;
  final String id;
  final int timestamp;
  final Map<String, dynamic> payload;

  String encode() => jsonEncode({
        'type': type,
        'id': id,
        'timestamp': timestamp,
        'payload': payload,
      });

  static WsMessage? tryDecode(dynamic raw) {
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map<String, dynamic>) return null;
      final type = (decoded['type'] ?? '').toString();
      if (type.isEmpty) return null;
      final payloadRaw = decoded['payload'];
      final payload = payloadRaw is Map<String, dynamic>
          ? payloadRaw
          : <String, dynamic>{};
      return WsMessage(
        type: type,
        id: (decoded['id'] ?? '').toString().isEmpty
            ? null
            : decoded['id'].toString(),
        timestamp: (decoded['timestamp'] as num?)?.toInt(),
        payload: payload,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Single file entry advertised by Windows PC for Android pull.
class OutgoingFileOffer {
  const OutgoingFileOffer({
    required this.fileId,
    required this.fileName,
    required this.fileSize,
    this.relativePath = '',
  });

  final String fileId;
  final String fileName;
  final String relativePath;
  final int fileSize;

  Map<String, dynamic> toJson() => {
        'fileId': fileId,
        'fileName': fileName,
        'relativePath': relativePath,
        'fileSize': fileSize,
      };

  factory OutgoingFileOffer.fromJson(Map<String, dynamic> json) {
    return OutgoingFileOffer(
      fileId: (json['fileId'] ?? '').toString(),
      fileName: (json['fileName'] ?? 'file.bin').toString(),
      relativePath: (json['relativePath'] ?? '').toString(),
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Batch of files pushed from Windows PC over WebSocket.
class OutgoingBatchOffer {
  const OutgoingBatchOffer({
    required this.batchId,
    required this.senderName,
    required this.files,
    required this.createdAt,
  });

  final String batchId;
  final String senderName;
  final List<OutgoingFileOffer> files;
  final DateTime createdAt;

  int get totalBytes => files.fold<int>(0, (sum, f) => sum + f.fileSize);

  Map<String, dynamic> toJson() => {
        'batchId': batchId,
        'senderName': senderName,
        'files': files.map((f) => f.toJson()).toList(),
      };

  factory OutgoingBatchOffer.fromJson(Map<String, dynamic> json) {
    final rawFiles = json['files'] as List<dynamic>? ?? const [];
    return OutgoingBatchOffer(
      batchId: (json['batchId'] ?? const Uuid().v4()).toString(),
      senderName: (json['senderName'] ?? 'Windows PC').toString(),
      files: rawFiles
          .whereType<Map<String, dynamic>>()
          .map(OutgoingFileOffer.fromJson)
          .toList(),
      createdAt: DateTime.now(),
    );
  }
}

/// Instant text / URL clipboard entry synchronized between PC and Android.
class ClipboardEntry {
  const ClipboardEntry({
    required this.id,
    required this.text,
    required this.sourceDeviceName,
    required this.isFromSelf,
    required this.timestamp,
  });

  final String id;
  final String text;
  final String sourceDeviceName;
  final bool isFromSelf;
  final DateTime timestamp;
}
