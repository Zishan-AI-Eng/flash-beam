enum TransferDirection { upload, download }

enum TransferStatus {
  queued,
  transferring,
  paused,
  verifying,
  completed,
  failed,
  cancelled,
}

extension TransferStatusX on TransferStatus {
  bool get isActive =>
      this == TransferStatus.queued ||
      this == TransferStatus.transferring ||
      this == TransferStatus.verifying;

  bool get isTerminal =>
      this == TransferStatus.completed ||
      this == TransferStatus.failed ||
      this == TransferStatus.cancelled;
}

/// Immutable snapshot of an in-flight, queued, or finished file transfer.
class TransferTask {
  const TransferTask({
    required this.transferId,
    required this.fileName,
    required this.totalBytes,
    required this.direction,
    required this.status,
    this.relativePath = '',
    this.localPath = '',
    this.remoteFileId,
    this.transferredBytes = 0,
    this.currentSpeedBps = 0,
    this.averageSpeedBps = 0,
    this.etaSeconds = 0,
    this.errorMessage,
    this.peerDeviceName = '',
    this.startedAt,
    this.completedAt,
    this.showFiveGhzHint = false,
    this.sha256,
  });

  final String transferId;
  final String fileName;
  final String relativePath;
  final String localPath;
  final String? remoteFileId;
  final int totalBytes;
  final int transferredBytes;
  final double currentSpeedBps;
  final double averageSpeedBps;
  final int etaSeconds;
  final TransferDirection direction;
  final TransferStatus status;
  final String? errorMessage;
  final String peerDeviceName;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final bool showFiveGhzHint;
  final String? sha256;

  double get progress {
    if (totalBytes <= 0) {
      return status == TransferStatus.completed ? 1.0 : 0.0;
    }
    return (transferredBytes / totalBytes).clamp(0.0, 1.0);
  }

  TransferTask copyWith({
    String? transferId,
    String? fileName,
    String? relativePath,
    String? localPath,
    String? remoteFileId,
    int? totalBytes,
    int? transferredBytes,
    double? currentSpeedBps,
    double? averageSpeedBps,
    int? etaSeconds,
    TransferDirection? direction,
    TransferStatus? status,
    String? errorMessage,
    bool clearError = false,
    String? peerDeviceName,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? showFiveGhzHint,
    String? sha256,
  }) {
    return TransferTask(
      transferId: transferId ?? this.transferId,
      fileName: fileName ?? this.fileName,
      relativePath: relativePath ?? this.relativePath,
      localPath: localPath ?? this.localPath,
      remoteFileId: remoteFileId ?? this.remoteFileId,
      totalBytes: totalBytes ?? this.totalBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      currentSpeedBps: currentSpeedBps ?? this.currentSpeedBps,
      averageSpeedBps: averageSpeedBps ?? this.averageSpeedBps,
      etaSeconds: etaSeconds ?? this.etaSeconds,
      direction: direction ?? this.direction,
      status: status ?? this.status,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      peerDeviceName: peerDeviceName ?? this.peerDeviceName,
      startedAt: startedAt ?? this.startedAt,
      completedAt: completedAt ?? this.completedAt,
      showFiveGhzHint: showFiveGhzHint ?? this.showFiveGhzHint,
      sha256: sha256 ?? this.sha256,
    );
  }
}

/// Persisted history item for completed or failed transfers.
class TransferHistoryEntry {
  const TransferHistoryEntry({
    required this.id,
    required this.fileName,
    required this.savedPath,
    required this.totalBytes,
    required this.averageSpeedBps,
    required this.direction,
    required this.succeeded,
    required this.peerDeviceName,
    required this.timestamp,
  });

  final String id;
  final String fileName;
  final String savedPath;
  final int totalBytes;
  final double averageSpeedBps;
  final TransferDirection direction;
  final bool succeeded;
  final String peerDeviceName;
  final DateTime timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'fileName': fileName,
        'savedPath': savedPath,
        'totalBytes': totalBytes,
        'averageSpeedBps': averageSpeedBps,
        'direction': direction.name,
        'succeeded': succeeded,
        'peerDeviceName': peerDeviceName,
        'timestamp': timestamp.toIso8601String(),
      };

  factory TransferHistoryEntry.fromJson(Map<String, dynamic> json) {
    final dirName = (json['direction'] ?? 'upload').toString();
    return TransferHistoryEntry(
      id: (json['id'] ?? '').toString(),
      fileName: (json['fileName'] ?? '').toString(),
      savedPath: (json['savedPath'] ?? '').toString(),
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      averageSpeedBps: (json['averageSpeedBps'] as num?)?.toDouble() ?? 0,
      direction: dirName == 'download'
          ? TransferDirection.download
          : TransferDirection.upload,
      succeeded: json['succeeded'] as bool? ?? true,
      peerDeviceName: (json['peerDeviceName'] ?? '').toString(),
      timestamp: DateTime.tryParse((json['timestamp'] ?? '').toString()) ??
          DateTime.now(),
    );
  }
}
