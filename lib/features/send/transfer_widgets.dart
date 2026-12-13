import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models/transfer_models.dart';

/// Displays live throughput (MB/s), average speed, ETA, byte progress,
/// and pause/resume/cancel controls for a single transfer task.
class TransferTaskCard extends StatelessWidget {
  const TransferTaskCard({
    super.key,
    required this.task,
    this.onPause,
    this.onResume,
    this.onCancel,
  });

  final TransferTask task;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isUpload = task.direction == TransferDirection.upload;
    final statusColor = switch (task.status) {
      TransferStatus.completed => FlashBeamTheme.accentEmerald,
      TransferStatus.failed || TransferStatus.cancelled => scheme.error,
      TransferStatus.paused => FlashBeamTheme.accentAmber,
      _ => scheme.primary,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isUpload ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                  size: 18,
                  color: statusColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (task.relativePath.isNotEmpty)
                        Text(
                          task.relativePath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _StatusBadge(status: task.status, color: statusColor),
                if (task.status == TransferStatus.transferring && onPause != null)
                  IconButton(
                    tooltip: 'Pause',
                    icon: const Icon(Icons.pause_rounded, size: 20),
                    onPressed: onPause,
                  ),
                if ((task.status == TransferStatus.paused ||
                        task.status == TransferStatus.failed) &&
                    onResume != null)
                  IconButton(
                    tooltip: 'Resume',
                    icon: const Icon(Icons.play_arrow_rounded, size: 20),
                    onPressed: onResume,
                  ),
                if (!task.status.isTerminal && onCancel != null)
                  IconButton(
                    tooltip: 'Cancel',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: onCancel,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: task.status == TransferStatus.verifying
                    ? null
                    : task.progress,
                minHeight: 7,
                backgroundColor: scheme.surfaceContainerHigh,
                color: statusColor,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              children: [
                Text(
                  '${formatBytes(task.transferredBytes)} / ${formatBytes(task.totalBytes)}',
                  style: theme.textTheme.bodySmall?.merge(
                    FlashBeamTheme.tabularDigits,
                  ),
                ),
                if (task.status == TransferStatus.transferring)
                  Text(
                    formatSpeed(task.currentSpeedBps),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        )
                        .merge(FlashBeamTheme.tabularDigits),
                  ),
                if (task.averageSpeedBps > 0)
                  Text(
                    'Avg ${formatSpeed(task.averageSpeedBps)}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant)
                        .merge(FlashBeamTheme.tabularDigits),
                  ),
                if (task.status == TransferStatus.transferring &&
                    task.etaSeconds > 0)
                  Text(
                    'ETA ${formatEta(task.etaSeconds)}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant)
                        .merge(FlashBeamTheme.tabularDigits),
                  ),
              ],
            ),
            if (task.errorMessage != null && task.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                task.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status, required this.color});

  final TransferStatus status;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final label = switch (status) {
      TransferStatus.queued => 'Queued',
      TransferStatus.transferring => 'Active',
      TransferStatus.paused => 'Paused',
      TransferStatus.verifying => 'Verifying',
      TransferStatus.completed => 'Done',
      TransferStatus.failed => 'Failed',
      TransferStatus.cancelled => 'Cancelled',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// Subtle non-blocking hint suggesting 5 GHz hotspot AP band when speeds stay < 12 MB/s.
class FiveGhzAdvisoryBanner extends StatelessWidget {
  const FiveGhzAdvisoryBanner({
    super.key,
    required this.onDismiss,
  });

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: FlashBeamTheme.accentAmber.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: FlashBeamTheme.accentAmber.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.wifi_tethering_rounded,
            color: FlashBeamTheme.accentAmber,
            size: 20,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Speed is below 12 MB/s. Switch your Android Hotspot AP Band to 5 GHz for 40–120+ MB/s speeds.',
              style: TextStyle(fontSize: 13),
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            icon: const Icon(Icons.close, size: 18),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}

/// Overall batch progress header shown when 2 or more transfers are queued/active.
class BatchProgressHeader extends StatelessWidget {
  const BatchProgressHeader({
    super.key,
    required this.tasks,
  });

  final List<TransferTask> tasks;

  @override
  Widget build(BuildContext context) {
    final relevant = tasks
        .where((t) =>
            t.status.isActive || t.status == TransferStatus.completed)
        .toList();
    if (relevant.length < 2 || !relevant.any((t) => t.status.isActive)) {
      return const SizedBox.shrink();
    }

    final completedCount =
        relevant.where((t) => t.status == TransferStatus.completed).length;
    final totalBytes = relevant.fold<int>(0, (s, t) => s + t.totalBytes);
    final transferredBytes = relevant.fold<int>(
      0,
      (s, t) =>
          s + (t.status == TransferStatus.completed ? t.totalBytes : t.transferredBytes),
    );
    final combinedSpeedBps = relevant
        .where((t) => t.status == TransferStatus.transferring)
        .fold<double>(0, (s, t) => s + t.currentSpeedBps);

    final progress = totalBytes > 0
        ? (transferredBytes / totalBytes).clamp(0.0, 1.0)
        : 0.0;
    final remainingBytes = (totalBytes - transferredBytes).clamp(0, totalBytes);
    final etaSeconds = combinedSpeedBps > 1
        ? (remainingBytes / combinedSpeedBps).ceil()
        : 0;

    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: scheme.primaryContainer.withValues(alpha: 0.22),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.layers_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Batch Progress: $completedCount / ${relevant.length} files',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                Text(
                  '${(progress * 100).toStringAsFixed(0)}%',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w700,
                      )
                      .merge(FlashBeamTheme.tabularDigits),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: scheme.surfaceContainerHigh,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 14,
              children: [
                Text(
                  '${formatBytes(transferredBytes)} / ${formatBytes(totalBytes)}',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.merge(FlashBeamTheme.tabularDigits),
                ),
                if (combinedSpeedBps > 0)
                  Text(
                    'Total ${formatSpeed(combinedSpeedBps)}',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        )
                        .merge(FlashBeamTheme.tabularDigits),
                  ),
                if (etaSeconds > 0)
                  Text(
                    'Batch ETA ${formatEta(etaSeconds)}',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.merge(FlashBeamTheme.tabularDigits),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
