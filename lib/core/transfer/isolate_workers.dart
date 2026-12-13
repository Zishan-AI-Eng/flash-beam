import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// Lightweight descriptor produced by recursive directory scanning in an Isolate.
class ScannedFileItem {
  const ScannedFileItem({
    required this.absolutePath,
    required this.fileName,
    required this.relativePath,
    required this.sizeBytes,
  });

  final String absolutePath;
  final String fileName;
  final String relativePath;
  final int sizeBytes;
}

/// Walks files and nested folders inside a background Isolate to keep the UI at 60+ FPS.
Future<List<ScannedFileItem>> scanPathsInIsolate(List<String> inputPaths) {
  final snapshot = List<String>.from(inputPaths);
  return Isolate.run(() async {
    final results = <ScannedFileItem>[];
    for (final rawPath in snapshot) {
      if (rawPath.isEmpty) continue;
      final type = await FileSystemEntity.type(rawPath, followLinks: false);
      if (type == FileSystemEntityType.file) {
        final file = File(rawPath);
        final stat = await file.stat();
        results.add(
          ScannedFileItem(
            absolutePath: file.path,
            fileName: p.basename(file.path),
            relativePath: '',
            sizeBytes: stat.size,
          ),
        );
      } else if (type == FileSystemEntityType.directory) {
        final rootDir = Directory(rawPath);
        final rootName = p.basename(p.normalize(rootDir.path));
        await for (final entity
            in rootDir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            final stat = await entity.stat();
            final relFromRoot = p.relative(entity.path, from: rootDir.path);
            final relDir = p.dirname(relFromRoot);
            final combinedRel = (relDir == '.' || relDir.isEmpty)
                ? rootName
                : p.join(rootName, relDir);
            results.add(
              ScannedFileItem(
                absolutePath: entity.path,
                fileName: p.basename(entity.path),
                relativePath: combinedRel.replaceAll('\\', '/'),
                sizeBytes: stat.size,
              ),
            );
          }
        }
      }
    }
    return results;
  });
}

/// Computes SHA-256 of a file using pure streaming inside a background Isolate.
Future<String> computeFileSha256InIsolate(String filePath) {
  return Isolate.run(() async {
    final digest = await sha256.bind(File(filePath).openRead()).first;
    return digest.toString();
  });
}
