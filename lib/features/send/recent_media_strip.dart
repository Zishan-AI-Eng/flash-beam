import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/android_media_service.dart';

/// Horizontal strip of recent Android Gallery photos/videos for 1-tap PC beaming.
class RecentMediaStrip extends StatefulWidget {
  const RecentMediaStrip({
    super.key,
    required this.isConnected,
    required this.onSendFilePaths,
  });

  final bool isConnected;
  final Future<void> Function(List<String> filePaths) onSendFilePaths;

  @override
  State<RecentMediaStrip> createState() => _RecentMediaStripState();
}

class _RecentMediaStripState extends State<RecentMediaStrip> {
  List<RecentMediaItem> _items = const [];
  final Set<String> _selectedUris = {};
  bool _loading = false;
  bool _sending = false;
  bool _permissionMissing = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && Platform.isAndroid) {
      _load(requestIfNeeded: false);
    }
  }

  Future<void> _load({required bool requestIfNeeded}) async {
    setState(() => _loading = true);
    if (requestIfNeeded) {
      await AndroidMediaService.requestPermission();
    }
    final items = await AndroidMediaService.fetchRecentMedia(limit: 15);
    if (mounted) {
      setState(() {
        _items = items;
        _permissionMissing = items.isEmpty;
        _loading = false;
      });
    }
  }

  Future<void> _beamSelected() async {
    if (_selectedUris.isEmpty || _sending) return;
    setState(() => _sending = true);
    final paths =
        await AndroidMediaService.resolveUrisToFiles(_selectedUris.toList());
    if (paths.isNotEmpty) {
      await widget.onSendFilePaths(paths);
    }
    if (mounted) {
      setState(() {
        _selectedUris.clear();
        _sending = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !Platform.isAndroid) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.only(top: 14),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.photo_library_rounded,
                    size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Text(
                  'Recent Photos & Videos',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                if (_selectedUris.isNotEmpty && widget.isConnected)
                  FilledButton(
                    onPressed: _sending ? null : _beamSelected,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, 32),
                    ),
                    child: Text(
                      _sending
                          ? 'Preparing...'
                          : 'Beam (${_selectedUris.length})',
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Refresh Media',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed:
                        _loading ? null : () => _load(requestIfNeeded: true),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_loading)
              const SizedBox(
                height: 76,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_permissionMissing || _items.isEmpty)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Grant Photos/Videos access to beam recent camera shots in 1 tap.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () => _load(requestIfNeeded: true),
                    child: const Text('Allow'),
                  ),
                ],
              )
            else
              SizedBox(
                height: 84,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final item = _items[index];
                    final selected = _selectedUris.contains(item.uri);
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          if (selected) {
                            _selectedUris.remove(item.uri);
                          } else {
                            _selectedUris.add(item.uri);
                          }
                        });
                      },
                      child: Stack(
                        children: [
                          Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary
                                    : Colors.transparent,
                                width: 2.5,
                              ),
                              color: scheme.surfaceContainerHigh,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: item.thumbnailBytes != null
                                ? Image.memory(
                                    item.thumbnailBytes!,
                                    fit: BoxFit.cover,
                                  )
                                : Icon(
                                    item.isVideo
                                        ? Icons.videocam_rounded
                                        : Icons.image_rounded,
                                  ),
                          ),
                          if (item.isVideo)
                            const Positioned(
                              left: 5,
                              bottom: 5,
                              child: Icon(
                                Icons.play_circle_filled_rounded,
                                size: 18,
                                color: Colors.white,
                              ),
                            ),
                          if (selected)
                            Positioned(
                              right: 5,
                              top: 5,
                              child: CircleAvatar(
                                radius: 10,
                                backgroundColor: scheme.primary,
                                child: Icon(
                                  Icons.check_rounded,
                                  size: 14,
                                  color: scheme.onPrimary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
