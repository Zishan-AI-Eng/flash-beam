import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

/// Manages Windows desktop window close-to-tray behavior and system tray menu.
class WindowsTrayService with TrayListener, WindowListener {
  WindowsTrayService({
    required this.onOpenDownloads,
    required this.onTogglePauseServer,
    required this.onQuit,
  });

  final Future<void> Function() onOpenDownloads;
  final Future<void> Function() onTogglePauseServer;
  final Future<void> Function() onQuit;

  bool _minimizeToTray = true;
  bool _serverPaused = false;
  bool _initialized = false;

  Future<void> init({
    required bool minimizeToTray,
    bool startMinimized = false,
  }) async {
    if (kIsWeb || !Platform.isWindows || _initialized) return;
    _initialized = true;
    _minimizeToTray = minimizeToTray;

    await windowManager.ensureInitialized();
    windowManager.addListener(this);
    await windowManager.setPreventClose(_minimizeToTray);

    trayManager.addListener(this);
    await trayManager.setIcon('assets/icons/tray_icon.ico');
    await trayManager.setToolTip('FlashBeam — Local Hotspot Transfer');
    await _rebuildMenu();
    if (startMinimized) {
      await windowManager.hide();
    }
  }

  Future<void> updateState({
    required bool minimizeToTray,
    required bool serverPaused,
  }) async {
    if (kIsWeb || !Platform.isWindows || !_initialized) return;
    if (_minimizeToTray != minimizeToTray) {
      _minimizeToTray = minimizeToTray;
      await windowManager.setPreventClose(_minimizeToTray);
    }
    if (_serverPaused != serverPaused) {
      _serverPaused = serverPaused;
      await _rebuildMenu();
    }
  }

  Future<void> _rebuildMenu() async {
    final menu = Menu(
      items: [
        MenuItem(key: 'open_app', label: 'Open FlashBeam'),
        MenuItem(key: 'open_downloads', label: 'Open Downloads Folder'),
        MenuItem(
          key: 'toggle_pause',
          label: _serverPaused ? 'Resume Server' : 'Pause Server',
        ),
        MenuItem.separator(),
        MenuItem(key: 'quit', label: 'Quit'),
      ],
    );
    await trayManager.setContextMenu(menu);
  }

  Future<void> showMainWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onTrayIconMouseDown() {
    showMainWindow();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open_app':
        showMainWindow();
        break;
      case 'open_downloads':
        onOpenDownloads();
        break;
      case 'toggle_pause':
        onTogglePauseServer();
        break;
      case 'quit':
        onQuit();
        break;
      default:
        break;
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (_minimizeToTray) {
      await windowManager.hide();
    } else {
      await onQuit();
    }
  }

  Future<void> dispose() async {
    if (!_initialized) return;
    trayManager.removeListener(this);
    windowManager.removeListener(this);
    try {
      await trayManager.destroy();
    } catch (_) {}
  }
}
