import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/models/transfer_models.dart';
import '../pairing/pairing_screen.dart';
import '../send/transfer_widgets.dart';

/// Desktop 2-pane Windows anchor dashboard with instant file/folder push,
/// live transfer telemetry, QR/PIN card, quick clipboard, and approval prompt.
class WindowsDashboard extends ConsumerStatefulWidget {
  const WindowsDashboard({super.key, this.isDraggingOver = false});

  final bool isDraggingOver;

  @override
  ConsumerState<WindowsDashboard> createState() => _WindowsDashboardState();
}

class _WindowsDashboardState extends ConsumerState<WindowsDashboard> {
  final TextEditingController _quickClipController = TextEditingController();

  @override
  void dispose() {
    _quickClipController.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Select Files to Beam to Android',
    );
    final paths = files
        .map((f) => f.path)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isNotEmpty) {
      await ref.read(flashBeamProvider.notifier).pushLocalPathsToMobile(paths);
    }
  }

  Future<void> _pickFolder() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select Folder to Beam to Android',
    );
    if (uri == null) return;
    final path = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    if (path.isNotEmpty) {
      await ref.read(flashBeamProvider.notifier).pushLocalPathsToMobile([path]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(flashBeamProvider);
    final notifier = ref.read(flashBeamProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Left main pane: Drop Zone + Active Transfers
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StatusHeaderBar(state: state, notifier: notifier),
                    const SizedBox(height: 16),
                    if (state.showFiveGhzBanner)
                      FiveGhzAdvisoryBanner(
                        onDismiss: notifier.dismissFiveGhzBanner,
                      ),
                    _DropAndSendZone(
                      onPickFiles: _pickFiles,
                      onPickFolder: _pickFolder,
                      connectedCount: state.connectedPeers.length,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Text(
                          'Transfers (${state.tasks.length})',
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
                    Expanded(
                      child: state.tasks.isEmpty
                          ? Center(
                              child: Text(
                                'Ready to receive at full 5 GHz LAN speed.\nSend files from Android or drop files here.',
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            )
                          : ListView.builder(
                              itemCount: state.tasks.length,
                              itemBuilder: (context, index) {
                                final task = state.tasks[index];
                                return TransferTaskCard(
                                  task: task,
                                  onPause: () =>
                                      notifier.pauseTask(task.transferId),
                                  onResume: () =>
                                      notifier.resumeTask(task.transferId),
                                  onCancel: () =>
                                      notifier.cancelTask(task.transferId),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              // Right sidebar: Pending Approval, QR Code & Quick Clipboard
              SizedBox(
                width: 310,
                child: ListView(
                  children: [
                    for (final req in state.pendingApprovals)
                      Card(
                        color: FlashBeamTheme.accentAmber.withValues(alpha: 0.16),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Approve ${req.deviceName}?',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: () =>
                                        notifier.resolvePendingApproval(
                                            req.deviceId, false),
                                    child: const Text('Deny'),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton(
                                    onPressed: () =>
                                        notifier.resolvePendingApproval(
                                            req.deviceId, true),
                                    child: const Text('Approve'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    PcQrPairingCard(
                      state: state,
                      onRotatePin: notifier.rotatePin,
                    ),
                    const SizedBox(height: 14),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Quick Clipboard Sync',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _quickClipController,
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      hintText: 'Send text/URL to phone...',
                                      border: OutlineInputBorder(),
                                    ),
                                    onSubmitted: (val) {
                                      notifier.sendClipboardText(val);
                                      _quickClipController.clear();
                                    },
                                  ),
                                ),
                                const SizedBox(width: 6),
                                IconButton.filled(
                                  icon: const Icon(Icons.send_rounded, size: 18),
                                  onPressed: () {
                                    notifier.sendClipboardText(
                                        _quickClipController.text);
                                    _quickClipController.clear();
                                  },
                                ),
                              ],
                            ),
                            if (state.clipboardEntries.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              InkWell(
                                onTap: () => Clipboard.setData(
                                  ClipboardData(
                                      text: state.clipboardEntries.first.text),
                                ),
                                child: Text(
                                  'Latest: ${state.clipboardEntries.first.text}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (widget.isDraggingOver)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: scheme.primary, width: 2.5),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.file_upload_rounded,
                          size: 56, color: scheme.primary),
                      const SizedBox(height: 10),
                      Text(
                        'Drop Files or Folders to Beam to Android',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _StatusHeaderBar extends StatelessWidget {
  const _StatusHeaderBar({required this.state, required this.notifier});

  final FlashBeamState state;
  final FlashBeamNotifier notifier;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeText = !state.serverRunning
        ? 'Offline'
        : (state.serverPaused ? 'Paused' : 'Listening');
    final statusColor = !state.serverRunning
        ? scheme.error
        : (state.serverPaused
            ? FlashBeamTheme.accentAmber
            : FlashBeamTheme.accentEmerald);

    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Chip(
          avatar: Icon(Icons.circle, size: 12, color: statusColor),
          label: Text('Server $activeText'),
        ),
        ActionChip(
          avatar: Icon(
            state.isUsbActive ? Icons.usb_rounded : Icons.wifi_rounded,
            size: 16,
            color: state.isUsbActive ? FlashBeamTheme.accentEmerald : null,
          ),
          label: Text(
            state.isUsbActive
                ? 'USB Cable LAN • ${state.activeIp}:${state.boundPort}'
                : '${state.activeIp}:${state.boundPort}',
            style: FlashBeamTheme.tabularDigits,
          ),
          onPressed: () => Clipboard.setData(
            ClipboardData(text: '${state.activeIp}:${state.boundPort}'),
          ),
        ),
        IconButton(
          tooltip: 'Refresh Network Adapter / IP',
          icon: const Icon(Icons.refresh_rounded, size: 18),
          onPressed: notifier.refreshAdapters,
        ),
        Chip(
          avatar: Icon(
            Icons.smartphone_rounded,
            size: 16,
            color: state.connectedPeers.isNotEmpty
                ? FlashBeamTheme.accentEmerald
                : scheme.onSurfaceVariant,
          ),
          label: Text(
            state.connectedPeers.isEmpty
                ? 'No Phone Connected'
                : state.connectedPeers.map((p) => p.deviceName).join(', '),
          ),
        ),
        OutlinedButton.icon(
          onPressed: notifier.toggleServerPause,
          icon: Icon(
            state.serverPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            size: 18,
          ),
          label: Text(state.serverPaused ? 'Resume Server' : 'Pause Server'),
        ),
      ],
    );
  }
}

class _DropAndSendZone extends StatelessWidget {
  const _DropAndSendZone({
    required this.onPickFiles,
    required this.onPickFolder,
    required this.connectedCount,
  });

  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;
  final int connectedCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: scheme.primary.withValues(alpha: 0.28),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 520;
          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: onPickFiles,
                icon: const Icon(Icons.attach_file_rounded, size: 18),
                label: const Text('Send Files'),
              ),
              OutlinedButton.icon(
                onPressed: onPickFolder,
                icon: const Icon(Icons.folder_copy_rounded, size: 18),
                label: const Text('Send Folder'),
              ),
            ],
          );

          final info = Row(
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(Icons.bolt_rounded, size: 32, color: scheme.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Push Files or Folders to Android',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      connectedCount > 0
                          ? 'Drag & drop anywhere on this window or select items to stream immediately.'
                          : 'Connect your Android phone via Hotspot QR or auto-discovery first.',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                info,
                const SizedBox(height: 12),
                actions,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}
