import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';

/// Instant 2-way Text & Link sync panel over the local WebSocket channel.
class ClipboardScreen extends ConsumerStatefulWidget {
  const ClipboardScreen({super.key});

  @override
  ConsumerState<ClipboardScreen> createState() => _ClipboardScreenState();
}

class _ClipboardScreenState extends ConsumerState<ClipboardScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    ref.read(flashBeamProvider.notifier).sendClipboardText(text);
    _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(flashBeamProvider);
    final notifier = ref.read(flashBeamProvider.notifier);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  maxLines: 3,
                  minLines: 1,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    hintText: 'Type text or paste a link to beam instantly...',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Paste & Send System Clipboard',
                icon: const Icon(Icons.content_paste_go_rounded),
                onPressed: notifier.pasteAndSendClipboard,
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: 'Send',
                icon: const Icon(Icons.send_rounded),
                onPressed: _send,
              ),
            ],
          ),
        ),
        SwitchListTile(
          dense: true,
          secondary: const Icon(Icons.sync_rounded),
          title: const Text('Auto-Sync System Clipboard'),
          subtitle: const Text(
            'Automatically sync copied text & links between PC and Phone',
          ),
          value: state.settings.autoSyncClipboard,
          onChanged: (v) => notifier.updateSettings(
            state.settings.copyWith(autoSyncClipboard: v),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: state.clipboardEntries.isEmpty
              ? const Center(
                  child: Text(
                    'No synced text or links yet.\nSend from either device over the local hotspot.',
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: state.clipboardEntries.length,
                  itemBuilder: (context, index) {
                    final item = state.clipboardEntries[index];
                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      child: ListTile(
                        title: SelectableText(item.text),
                        subtitle: Text(
                          '${item.isFromSelf ? 'You' : item.sourceDeviceName} • ${_formatClock(item.timestamp)}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Copy',
                          icon: const Icon(Icons.copy_rounded),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: item.text),
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Copied to clipboard'),
                                  duration: Duration(seconds: 1),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  String _formatClock(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}
