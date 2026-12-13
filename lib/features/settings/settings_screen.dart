import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/platform/usb_bridge_service.dart';
import '../../core/platform/windows_startup_service.dart';

/// Application settings screen (save folder, concurrency, adapter, trusted devices, theme, and optional Windows firewall section).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({
    super.key,
    this.windowsFirewallSection,
  });

  /// Optional platform-specific firewall helper card injected on Windows.
  final Widget? windowsFirewallSection;

  Future<void> _pickSaveFolder(
    BuildContext context,
    WidgetRef ref,
    FlashBeamState state,
  ) async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select FlashBeam Save Folder',
      initialDirectory: state.settings.saveDirectory.isNotEmpty
          ? state.settings.saveDirectory
          : null,
    );
    if (uri == null) return;
    final path = uri.scheme == 'file' ? uri.toFilePath() : uri.toString();
    if (path.isNotEmpty) {
      await ref.read(flashBeamProvider.notifier).updateSettings(
            state.settings.copyWith(saveDirectory: path),
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(flashBeamProvider);
    final notifier = ref.read(flashBeamProvider.notifier);
    final settings = state.settings;
    final isWindows = !kIsWeb && Platform.isWindows;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Transfer & Storage',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.folder_rounded),
                title: const Text('Save Folder'),
                subtitle: Text(
                  settings.saveDirectory.isEmpty
                      ? 'Downloads/FlashBeam'
                      : settings.saveDirectory,
                ),
                trailing: OutlinedButton(
                  onPressed: () => _pickSaveFolder(context, ref, state),
                  child: const Text('Change'),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.speed_rounded),
                title: Text(
                  'Parallel Streams (${settings.maxConcurrency})',
                ),
                subtitle: Slider(
                  min: 1,
                  max: 6,
                  divisions: 5,
                  value: settings.maxConcurrency.toDouble(),
                  label: '${settings.maxConcurrency}',
                  onChanged: (v) => notifier.updateSettings(
                    settings.copyWith(maxConcurrency: v.round()),
                  ),
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.verified_user_rounded),
                title: const Text('Verify SHA-256 Checksum'),
                subtitle: const Text(
                  'Verify file hash in a background isolate (slightly slower on multi-GB files)',
                ),
                value: settings.verifySha256,
                onChanged: (v) => notifier.updateSettings(
                  settings.copyWith(verifySha256: v),
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.bolt_rounded),
                title: const Text('Auto-Accept From Trusted PC'),
                subtitle: const Text(
                  'Automatically pull files pushed from paired Windows PC',
                ),
                value: settings.autoAcceptTrusted,
                onChanged: (v) => notifier.updateSettings(
                  settings.copyWith(autoAcceptTrusted: v),
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(Icons.sync_rounded),
                title: const Text('Auto-Sync System Clipboard'),
                subtitle: const Text(
                  'Automatically beam copied text/links over the active local connection',
                ),
                value: settings.autoSyncClipboard,
                onChanged: (v) => notifier.updateSettings(
                  settings.copyWith(autoSyncClipboard: v),
                ),
              ),
              if (isWindows) ...[
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.public_rounded),
                  title: const Text('Browser Guest Web Share'),
                  subtitle: const Text(
                    'Host a PIN-protected web drop page at http://<PC-IP>:<port>/ for phones without the app',
                  ),
                  value: settings.webShareEnabled,
                  onChanged: (v) => notifier.updateSettings(
                    settings.copyWith(webShareEnabled: v),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.lock_rounded),
                  title: const Text('Encrypt LAN Traffic (HTTPS / WSS)'),
                  subtitle: const Text(
                    'Uses a pinned self-signed TLS certificate for shared/office Wi-Fi security (re-scan QR when toggled)',
                  ),
                  value: settings.useTls,
                  onChanged: (v) => notifier.updateSettings(
                    settings.copyWith(useTls: v),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text('Appearance & System',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              SwitchListTile(
                secondary: const Icon(Icons.dark_mode_rounded),
                title: const Text('Dark Mode'),
                value: settings.darkMode,
                onChanged: (v) => notifier.updateSettings(
                  settings.copyWith(darkMode: v),
                ),
              ),
              if (isWindows) ...[
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.minimize_rounded),
                  title: const Text('Minimize to System Tray on Close'),
                  subtitle: const Text(
                    'Keep FlashBeam server running silently in the background',
                  ),
                  value: settings.minimizeToTray,
                  onChanged: (v) => notifier.updateSettings(
                    settings.copyWith(minimizeToTray: v),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.power_settings_new_rounded),
                  title: const Text('Launch on Windows Startup (Minimized)'),
                  subtitle: const Text(
                    'Start FlashBeam silently in the system tray when you sign in',
                  ),
                  value: settings.launchOnStartup,
                  onChanged: (v) async {
                    final ok = await WindowsStartupService.setEnabled(v);
                    await notifier.updateSettings(
                      settings.copyWith(launchOnStartup: ok ? v : settings.launchOnStartup),
                    );
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_active_rounded),
                  title: const Text('Completion Toast Notification'),
                  subtitle: const Text(
                    'Show a Windows notification when a file batch finishes',
                  ),
                  value: settings.notifyOnComplete,
                  onChanged: (v) => notifier.updateSettings(
                    settings.copyWith(notifyOnComplete: v),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.settings_ethernet_rounded),
                  title: const Text('Preferred Network Adapter'),
                  subtitle: Text(
                    settings.preferredAdapterIp ?? 'Auto (Hotspot / Wi-Fi priority)',
                  ),
                  trailing: DropdownButton<String?>(
                    value: state.adapters.any(
                      (a) => a.ip == settings.preferredAdapterIp,
                    )
                        ? settings.preferredAdapterIp
                        : null,
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Auto'),
                      ),
                      for (final adapter in state.adapters)
                        DropdownMenuItem<String?>(
                          value: adapter.ip,
                          child: Text('${adapter.name} (${adapter.ip})'),
                        ),
                    ],
                    onChanged: (selectedIp) {
                      notifier.updateSettings(
                        selectedIp == null
                            ? settings.copyWith(clearPreferredAdapterIp: true)
                            : settings.copyWith(preferredAdapterIp: selectedIp),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        if (windowsFirewallSection != null) ...[
          const SizedBox(height: 16),
          windowsFirewallSection!,
        ],
        if (isWindows) ...[
          const SizedBox(height: 16),
          _UsbCableBridgeCard(
            httpPort: state.boundPort,
            isUsbTetheringActive: state.isUsbActive,
            onRefreshAdapters: notifier.refreshAdapters,
          ),
        ],
        const SizedBox(height: 16),
        Text('Trusted Devices (${state.trustedDevices.length})',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: state.trustedDevices.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No paired trusted devices.'),
                )
              : Column(
                  children: [
                    for (final device in state.trustedDevices)
                      ListTile(
                        leading: const Icon(Icons.devices_rounded),
                        title: Text(device.deviceName),
                        subtitle: Text(device.platform),
                        trailing: TextButton(
                          onPressed: () =>
                              notifier.revokeTrustedDevice(device.deviceId),
                          child: const Text('Revoke'),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _UsbCableBridgeCard extends StatefulWidget {
  const _UsbCableBridgeCard({
    required this.httpPort,
    required this.isUsbTetheringActive,
    required this.onRefreshAdapters,
  });

  final int httpPort;
  final bool isUsbTetheringActive;
  final Future<void> Function() onRefreshAdapters;

  @override
  State<_UsbCableBridgeCard> createState() => _UsbCableBridgeCardState();
}

class _UsbCableBridgeCardState extends State<_UsbCableBridgeCard> {
  List<String> _adbDevices = const [];
  bool _busy = false;
  String? _message;

  Future<void> _enableAdbBridge() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final devices = await UsbBridgeService.listConnectedAdbDevices();
    var ok = false;
    if (devices.isNotEmpty) {
      ok = await UsbBridgeService.enableAdbReverse(port: widget.httpPort);
    }
    await widget.onRefreshAdapters();
    if (mounted) {
      setState(() {
        _adbDevices = devices;
        _busy = false;
        _message = devices.isEmpty
            ? 'No ADB phone detected. Enable USB Tethering on phone (no ADB needed) or enable USB Debugging.'
            : (ok
                ? 'ADB USB tunnel ready on port ${widget.httpPort}! Tap "USB Cable" on your phone.'
                : 'adb reverse failed. Ensure USB debugging is authorized on phone.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.usb_rounded,
                  color: widget.isUsbTetheringActive
                      ? FlashBeamTheme.accentEmerald
                      : Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'USB Cable Direct Mode',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              widget.isUsbTetheringActive
                  ? 'USB Tethering adapter detected! Ready for full wired speed without Wi-Fi.'
                  : 'For 40–100+ MB/s without 5 GHz Wi-Fi: enable USB Tethering on Android (recommended) or bridge via ADB.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_message != null) ...[
              const SizedBox(height: 8),
              Text(
                _message!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _adbDevices.isNotEmpty
                          ? FlashBeamTheme.accentEmerald
                          : FlashBeamTheme.accentAmber,
                    ),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _enableAdbBridge,
              icon: const Icon(Icons.cable_rounded, size: 18),
              label: Text(
                _busy ? 'Checking USB...' : 'Detect USB / Enable ADB Bridge',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
