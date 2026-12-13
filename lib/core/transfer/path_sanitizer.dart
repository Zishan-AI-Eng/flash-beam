import 'dart:io';

import 'package:path/path.dart' as p;

/// Sanitizes incoming UTF-8 percent-encoded filenames and relative folder paths,
/// preventing path-traversal attacks and resolving filename collisions safely.
class PathSanitizer {
  PathSanitizer._();

  static String decodeHeaderValue(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    try {
      return Uri.decodeComponent(raw);
    } catch (_) {
      return raw;
    }
  }

  /// Sanitizes a single filename, removing path separators and invalid characters.
  static String sanitizeFileName(String rawName) {
    var decoded = decodeHeaderValue(rawName).trim();
    decoded = decoded.replaceAll('\\', '/');
    if (decoded.contains('/')) {
      decoded = decoded.split('/').last;
    }
    decoded = decoded.replaceAll(RegExp(r'[\x00-\x1F<>:"|?*]'), '_').trim();
    if (decoded.isEmpty || decoded == '.' || decoded == '..') {
      return 'file_${DateTime.now().millisecondsSinceEpoch}';
    }
    return decoded;
  }

  /// Sanitizes a relative subdirectory path, dropping traversal (`..`) and drive prefixes.
  static String sanitizeRelativeDir(String rawRelative) {
    var decoded = decodeHeaderValue(rawRelative).trim();
    if (decoded.isEmpty) return '';
    decoded = decoded.replaceAll('\\', '/');
    decoded = decoded.replaceFirst(RegExp(r'^[a-zA-Z]:'), '');

    final safeSegments = <String>[];
    for (final segment in decoded.split('/')) {
      final clean = segment.replaceAll(RegExp(r'[\x00-\x1F<>:"|?*]'), '_').trim();
      if (clean.isEmpty || clean == '.' || clean == '..') {
        if (clean == '..') {
          throw ArgumentError('Path traversal segment ".." is not allowed.');
        }
        continue;
      }
      safeSegments.add(clean);
    }
    return safeSegments.join('/');
  }

  /// Resolves a safe destination [File] strictly inside [baseDirectory].
  static File resolveDestinationFile({
    required String baseDirectory,
    required String fileName,
    String relativeDir = '',
  }) {
    final safeName = sanitizeFileName(fileName);
    final safeRel = sanitizeRelativeDir(relativeDir);
    final baseNorm = p.normalize(p.absolute(baseDirectory));
    final targetDir = safeRel.isEmpty
        ? baseNorm
        : p.normalize(p.joinAll([baseNorm, ...safeRel.split('/')]));

    if (!_isWithinBase(baseNorm, targetDir)) {
      throw ArgumentError('Resolved directory escapes base directory.');
    }

    final candidate = p.normalize(p.join(targetDir, safeName));
    if (!_isWithinBase(baseNorm, candidate)) {
      throw ArgumentError('Resolved file path escapes base directory.');
    }
    return File(candidate);
  }

  /// Returns a non-colliding [File] path, appending ` (1)`, ` (2)`, etc. if needed.
  static Future<File> ensureUniqueFile(File desiredFile) async {
    if (!await desiredFile.exists()) return desiredFile;
    final dir = desiredFile.parent.path;
    final base = p.basenameWithoutExtension(desiredFile.path);
    final ext = p.extension(desiredFile.path);
    var counter = 1;
    while (true) {
      final candidate = File(p.join(dir, '$base ($counter)$ext'));
      if (!await candidate.exists()) {
        return candidate;
      }
      counter++;
    }
  }

  static bool _isWithinBase(String baseAbs, String targetAbs) {
    final normalizedBase = p.normalize(baseAbs);
    final normalizedTarget = p.normalize(targetAbs);
    if (Platform.isWindows) {
      final lowerBase = normalizedBase.toLowerCase();
      final lowerTarget = normalizedTarget.toLowerCase();
      return lowerTarget == lowerBase ||
          lowerTarget.startsWith('$lowerBase${Platform.pathSeparator}');
    }
    return normalizedTarget == normalizedBase ||
        normalizedTarget.startsWith('$normalizedBase${Platform.pathSeparator}');
  }
}
