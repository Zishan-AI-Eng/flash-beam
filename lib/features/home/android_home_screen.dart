import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/transfer_models.dart';
import '../../core/network/ws_client.dart';
import '../pairing/qr_scanner_screen.dart';
import '../receive/incoming_offer_sheet.dart';
import '../send/recent_media_strip.dart';
import '../send/transfer_widgets.dart';

/// Thumb-friendly Android mobile dashboard optimized for 1-tap hotspot sending.
class AndroidHomeScreen extends ConsumerWidget {
  const AndroidHomeScreen({
    super.key,
    required this.onOpenPairingTab,
  });

  final VoidCallback onOpenPairingTab;

  Future<void> _pickAndSend(
    WidgetRef ref, {
    required FileType type,
  }) async {
    final files = await FilePicker.pickFiles(type: type);
    final paths = files
        .map((f) => f.path)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isNotEmpty) {
      await ref.read(flashBeamProvider.notifier).sendPathsToPc(paths);
    }
  }

  Future<void> _pickAndSendFolder(WidgetRef ref) async {
    final uri = await FilePicker.pickDirectory();
    if (uri == null) return;
    final path = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    if (path.isNotEmpty) {
      await ref.read(flashBeamProvider.notifier).sendPathsToPc([path]);
    }
  }

  Future<void> _scanQr(BuildContext context, WidgetRef ref) async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (raw != null && raw.isNotEmpty) {
      await ref.read(flashBeamProvider.notifier).pairFromQrString(raw);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(flashBeamProvider);
    final notifier = ref.read(flashBeamProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final host = state.activeHost;
    final isWsUp = state.wsState == WsConnectionState.connected;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      host != null
                          ? Icons.computer_rounded
                          : Icons.wifi_find_rounded,
                      color: host != null
                          ? FlashBeamTheme.accentEmerald
                          : scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            host != null
                                ? host.deviceName
                                : 'No Windows PC Connected',
                            style: Theme.of(context)
                                .textTheme
                                .titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            host != null
                                ? '${host.ip}:${host.port} • ${isWsUp ? 'Live Link Active' : 'Reconnecting...'}'
                                : 'Turn on 5 GHz Mobile Hotspot & open FlashBeam on PC',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (host != null)
                      IconButton(
                        tooltip: 'Disconnect',
                        icon: const Icon(Icons.link_off_rounded),
                        onPressed: notifier.disconnectFromHost,
                      ),
                  ],
                ),
                if (host == null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _scanQr(context, ref),
                          icon: const Icon(Icons.qr_code_scanner_rounded,
                              size: 18),
                          label: const Text('Scan QR'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onOpenPairingTab,
                          icon: const Icon(Icons.radar_rounded, size: 18),
                          label: Text(
                            state.discoveredHosts.isEmpty
                                ? 'Find PC'
                                : '${state.discoveredHosts.length} Found',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (state.showFiveGhzBanner)
          FiveGhzAdvisoryBanner(onDismiss: notifier.dismissFiveGhzBanner),
        for (final batch in state.pendingOffers)
          IncomingOfferCard(
            batch: batch,
            onAccept: () => notifier.acceptOutgoingOffer(batch),
            onDecline: () => notifier.declineOutgoingOffer(batch),
          ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: host == null
                    ? null
                    : () => _pickAndSend(ref, type: FileType.any),
                icon: const Icon(Icons.upload_file_rounded),
                label: const Text('Send Files'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: host == null
                    ? null
                    : () => _pickAndSend(ref, type: FileType.media),
                icon: const Icon(Icons.perm_media_rounded),
                label: const Text('Photos/Videos'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: host == null ? null : () => _pickAndSendFolder(ref),
          icon: const Icon(Icons.folder_rounded),
          label: const Text('Send Entire Folder'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(46),
          ),
        ),
        RecentMediaStrip(
          isConnected: host != null,
          onSendFilePaths: (paths) => notifier.sendPathsToPc(paths),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Text(
              'Active & Recent (${state.tasks.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Spacer(),
            if (state.tasks.any((t) => t.status.isTerminal))
              TextButton(
                onPressed: notifier.clearCompletedTasks,
                child: const Text('Clear Done'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        BatchProgressHeader(tasks: state.tasks),
        if (state.tasks.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                'Pick files, media, or share straight from Gallery → Share → FlashBeam.',
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        for (final task in state.tasks)
          TransferTaskCard(
            task: task,
            onPause: () => notifier.pauseTask(task.transferId),
            onResume: () => notifier.resumeTask(task.transferId),
            onCancel: () => notifier.cancelTask(task.transferId),
          ),
      ],
    );
  }
}
