import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'app/theme.dart';
import 'core/platform/android_share_service.dart';
import 'core/platform/notification_service.dart';
import 'core/platform/storage_service.dart';
import 'core/platform/transfer_keepalive_service.dart';
import 'core/platform/windows_firewall_service.dart';
import 'core/platform/windows_tray_service.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final startMinimized = args.contains('--minimized');

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: _NativePlatformHost(startMinimized: startMinimized),
    ),
  );
}

class _NativePlatformHost extends ConsumerStatefulWidget {
  const _NativePlatformHost({this.startMinimized = false});

  final bool startMinimized;

  @override
  ConsumerState<_NativePlatformHost> createState() =>
      _NativePlatformHostState();
}

class _NativePlatformHostState extends ConsumerState<_NativePlatformHost> {
  WindowsTrayService? _trayService;
  AndroidShareService? _shareService;
  StreamSubscription<AndroidSharePayload>? _shareSub;
  bool _isDraggingOver = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_bindNativeServices);
  }

  Future<void> _bindNativeServices() async {
    final notifier = ref.read(flashBeamProvider.notifier);
    notifier.onKeepaliveChanged = TransferKeepaliveService.setActive;
    notifier.onDownloadCompletedPublish = (src, name, rel) =>
        StorageService.publishAndroidDownload(
          sourcePath: src,
          fileName: name,
          relativeSubdir: rel,
        );
    notifier.onBatchCompleted = (count, totalBytes) =>
        NotificationService.showBatchCompletedToast(
          fileCount: count,
          totalSizeFormatted: formatBytes(totalBytes),
        );

    if (!kIsWeb && Platform.isWindows) {
      final state = ref.read(flashBeamProvider);
      _trayService = WindowsTrayService(
        onOpenDownloads: () =>
            notifier.openFolder(ref.read(flashBeamProvider).settings.saveDirectory),
        onTogglePauseServer: notifier.toggleServerPause,
        onQuit: () async {
          await _trayService?.dispose();
          exit(0);
        },
      );
      await _trayService!.init(
        minimizeToTray: state.settings.minimizeToTray,
        startMinimized: widget.startMinimized,
      );
    }

    if (!kIsWeb && Platform.isAndroid) {
      await StorageService.requestRecommendedPermissions();
      _shareService = AndroidShareService();
      _shareSub = _shareService!.stream.listen((payload) {
        notifier.handleSharedFilesOrText(
          filePaths: payload.filePaths,
          sharedText: payload.sharedText,
        );
      });
      await _shareService!.init();
    }
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _shareService?.dispose();
    _trayService?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(flashBeamProvider);

    if (!kIsWeb && Platform.isWindows) {
      _trayService?.updateState(
        minimizeToTray: state.settings.minimizeToTray,
        serverPaused: state.serverPaused,
      );
    }

    final isWindows = !kIsWeb && Platform.isWindows;
    return FlashBeamApp(
      windowsFirewallSection: isWindows
          ? WindowsFirewallCard(httpPort: state.boundPort)
          : null,
      windowsDropDecorator: isWindows
          ? (ctx, childBuilder) {
              return DropTarget(
                onDragEntered: (_) => setState(() => _isDraggingOver = true),
                onDragExited: (_) => setState(() => _isDraggingOver = false),
                onDragDone: (details) async {
                  setState(() => _isDraggingOver = false);
                  final paths = details.files
                      .map((f) => f.path)
                      .where((p) => p.isNotEmpty)
                      .toList();
                  if (paths.isNotEmpty) {
                    await ref
                        .read(flashBeamProvider.notifier)
                        .pushLocalPathsToMobile(paths);
                  }
                },
                child: childBuilder(_isDraggingOver),
              );
            }
          : null,
    );
  }
}
