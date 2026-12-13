import 'dart:io';

import 'package:uuid/uuid.dart';

import '../models/ws_message.dart';
import '../transfer/isolate_workers.dart';

class RegisteredOutgoingFile {
  const RegisteredOutgoingFile({
    required this.fileId,
    required this.file,
    required this.offer,
  });

  final String fileId;
  final File file;
  final OutgoingFileOffer offer;
}

/// Stores queued PC -> Mobile files keyed by `fileId` for `/api/v1/download/:fileId`.
class OutgoingFileRegistry {
  final Map<String, RegisteredOutgoingFile> _entries = {};

  List<RegisteredOutgoingFile> get entries =>
      List.unmodifiable(_entries.values);

  File? lookup(String fileId) => _entries[fileId]?.file;

  /// Scans [paths] in an Isolate and registers all files into a single [OutgoingBatchOffer].
  Future<OutgoingBatchOffer> registerPaths({
    required List<String> paths,
    required String senderName,
  }) async {
    final scanned = await scanPathsInIsolate(paths);
    final offers = <OutgoingFileOffer>[];
    for (final item in scanned) {
      final fileId = const Uuid().v4();
      final offer = OutgoingFileOffer(
        fileId: fileId,
        fileName: item.fileName,
        relativePath: item.relativePath,
        fileSize: item.sizeBytes,
      );
      _entries[fileId] = RegisteredOutgoingFile(
        fileId: fileId,
        file: File(item.absolutePath),
        offer: offer,
      );
      offers.add(offer);
    }
    return OutgoingBatchOffer(
      batchId: const Uuid().v4(),
      senderName: senderName,
      files: offers,
      createdAt: DateTime.now(),
    );
  }

  /// Registers a single file directly without Isolate overhead.
  Future<OutgoingBatchOffer> registerSingleFile({
    required File file,
    required String senderName,
    String relativePath = '',
  }) async {
    final fileId = const Uuid().v4();
    final size = await file.length();
    final name = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : file.path.split(Platform.pathSeparator).last;
    final offer = OutgoingFileOffer(
      fileId: fileId,
      fileName: name,
      relativePath: relativePath,
      fileSize: size,
    );
    _entries[fileId] = RegisteredOutgoingFile(
      fileId: fileId,
      file: file,
      offer: offer,
    );
    return OutgoingBatchOffer(
      batchId: const Uuid().v4(),
      senderName: senderName,
      files: [offer],
      createdAt: DateTime.now(),
    );
  }

  void removeBatch(OutgoingBatchOffer batch) {
    for (final file in batch.files) {
      _entries.remove(file.fileId);
    }
  }

  void clear() {
    _entries.clear();
  }
}
