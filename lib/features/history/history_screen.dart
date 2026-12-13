import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/transfer_models.dart';

/// Chronological transfer history with Open File and Open Folder actions.
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(flashBeamProvider);
    final notifier = ref.read(flashBeamProvider.notifier);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Text(
                'Transfer History (${state.history.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Spacer(),
              if (state.history.isNotEmpty)
                TextButton.icon(
                  onPressed: notifier.clearHistory,
                  icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                  label: const Text('Clear'),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: state.history.isEmpty
              ? const Center(child: Text('No completed transfers yet.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: state.history.length,
                  itemBuilder: (context, index) {
                    final entry = state.history[index];
                    final isUpload = entry.direction == TransferDirection.upload;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: (entry.succeeded
                                  ? FlashBeamTheme.accentEmerald
                                  : Theme.of(context).colorScheme.error)
                              .withValues(alpha: 0.16),
                          child: Icon(
                            isUpload
                                ? Icons.north_east_rounded
                                : Icons.south_west_rounded,
                            color: entry.succeeded
                                ? FlashBeamTheme.accentEmerald
                                : Theme.of(context).colorScheme.error,
                          ),
                        ),
                        title: Text(
                          entry.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${formatBytes(entry.totalBytes)} • Avg ${formatSpeed(entry.averageSpeedBps)} • ${entry.peerDeviceName}',
                          style: FlashBeamTheme.tabularDigits,
                        ),
                        trailing: entry.savedPath.isNotEmpty
                            ? Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: 'Open File',
                                    icon: const Icon(Icons.open_in_new_rounded),
                                    onPressed: () =>
                                        notifier.openFile(entry.savedPath),
                                  ),
                                  IconButton(
                                    tooltip: 'Open Folder',
                                    icon: const Icon(Icons.folder_open_rounded),
                                    onPressed: () =>
                                        notifier.openFolder(entry.savedPath),
                                  ),
                                ],
                              )
                            : null,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
