import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/clipboard/clipboard_screen.dart';
import '../features/history/history_screen.dart';
import '../features/home/android_home_screen.dart';
import '../features/home/windows_dashboard.dart';
import '../features/pairing/pairing_screen.dart';
import '../features/settings/settings_screen.dart';
import 'providers.dart';
import 'theme.dart';

typedef WindowsDropDecorator = Widget Function(
  BuildContext context,
  Widget Function(bool isDraggingOver) builder,
);

/// Root Material 3 FlashBeam application adapting cleanly between Windows Desktop and Android Mobile.
class FlashBeamApp extends ConsumerWidget {
  const FlashBeamApp({
    super.key,
    this.windowsDropDecorator,
    this.windowsFirewallSection,
  });

  final WindowsDropDecorator? windowsDropDecorator;
  final Widget? windowsFirewallSection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = ref.watch(
      flashBeamProvider.select((s) => s.settings.darkMode),
    );
    return MaterialApp(
      title: 'FlashBeam',
      debugShowCheckedModeBanner: false,
      themeMode: darkMode ? ThemeMode.dark : ThemeMode.light,
      darkTheme: FlashBeamTheme.dark(),
      theme: FlashBeamTheme.light(),
      home: _FlashBeamShell(
        windowsDropDecorator: windowsDropDecorator,
        windowsFirewallSection: windowsFirewallSection,
      ),
    );
  }
}

class _FlashBeamShell extends ConsumerStatefulWidget {
  const _FlashBeamShell({
    this.windowsDropDecorator,
    this.windowsFirewallSection,
  });

  final WindowsDropDecorator? windowsDropDecorator;
  final Widget? windowsFirewallSection;

  @override
  ConsumerState<_FlashBeamShell> createState() => _FlashBeamShellState();
}

class _FlashBeamShellState extends ConsumerState<_FlashBeamShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    ref.listen<String?>(
      flashBeamProvider.select((s) => s.statusNotice),
      (prev, next) {
        if (next != null && next.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(next)));
          ref.read(flashBeamProvider.notifier).clearStatusNotice();
        }
      },
    );

    final isDesktop =
        (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) ||
            MediaQuery.sizeOf(context).width >= 900;

    if (isDesktop) {
      Widget dashboardBuilder(bool isDragging) {
        return switch (_selectedIndex) {
          0 => WindowsDashboard(isDraggingOver: isDragging),
          1 => const PairingScreen(),
          2 => const ClipboardScreen(),
          3 => const HistoryScreen(),
          _ => SettingsScreen(
              windowsFirewallSection: widget.windowsFirewallSection,
            ),
        };
      }

      final body = widget.windowsDropDecorator != null
          ? widget.windowsDropDecorator!(context, dashboardBuilder)
          : dashboardBuilder(false);

      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (i) => setState(() => _selectedIndex = i),
              labelType: NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Column(
                  children: [
                    Icon(
                      Icons.flash_on_rounded,
                      size: 30,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'FlashBeam',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.dashboard_outlined),
                  selectedIcon: Icon(Icons.dashboard_rounded),
                  label: Text('Transfer'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.qr_code_2_outlined),
                  selectedIcon: Icon(Icons.qr_code_2_rounded),
                  label: Text('Pairing'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.content_paste_outlined),
                  selectedIcon: Icon(Icons.content_paste_rounded),
                  label: Text('Clipboard'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.history_outlined),
                  selectedIcon: Icon(Icons.history_rounded),
                  label: Text('History'),
                ),
                NavigationRailDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings_rounded),
                  label: Text('Settings'),
                ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ],
        ),
      );
    }

    // Android / Mobile bottom-navigation layout
    final pages = [
      AndroidHomeScreen(
        onOpenPairingTab: () => setState(() => _selectedIndex = 1),
      ),
      const PairingScreen(),
      const ClipboardScreen(),
      const HistoryScreen(),
      SettingsScreen(windowsFirewallSection: widget.windowsFirewallSection),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.flash_on_rounded, size: 22),
            SizedBox(width: 8),
            Text('FlashBeam'),
          ],
        ),
      ),
      body: pages[_selectedIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (i) => setState(() => _selectedIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.bolt_outlined),
            selectedIcon: Icon(Icons.bolt_rounded),
            label: 'Send',
          ),
          NavigationDestination(
            icon: Icon(Icons.qr_code_scanner_outlined),
            selectedIcon: Icon(Icons.qr_code_scanner_rounded),
            label: 'Pair',
          ),
          NavigationDestination(
            icon: Icon(Icons.content_paste_outlined),
            selectedIcon: Icon(Icons.content_paste_rounded),
            label: 'Clip',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history_rounded),
            label: 'History',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}
