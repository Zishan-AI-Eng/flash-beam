import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../core/models/ws_message.dart';

/// Card shown on Android when Windows PC pushes an incoming file/folder offer
/// and auto-accept is disabled.
class IncomingOfferCard extends StatelessWidget {
  const IncomingOfferCard({
    super.key,
    required this.batch,
    required this.onAccept,
    required this.onDecline,
  });

  final OutgoingBatchOffer batch;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: scheme.primaryContainer.withValues(alpha: 0.28),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.download_for_offline_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Incoming from ${batch.senderName}',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                Text(
                  formatBytes(batch.totalBytes),
                  style: Theme.of(context)
                      .textTheme
                      .labelMedium
                      ?.merge(FlashBeamTheme.tabularDigits),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${batch.files.length} file(s): ${batch.files.take(3).map((f) => f.fileName).join(', ')}${batch.files.length > 3 ? '...' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                  onPressed: onDecline,
                  child: const Text('Decline'),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  onPressed: onAccept,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Accept & Download'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
