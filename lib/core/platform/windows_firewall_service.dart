import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../config/app_config.dart';

class FirewallRuleStatus {
  const FirewallRuleStatus({
    required this.tcpAllowed,
    required this.udpAllowed,
    this.error,
  });

  final bool tcpAllowed;
  final bool udpAllowed;
  final String? error;

  bool get allConfigured => tcpAllowed && udpAllowed;
}

/// Inspects and configures Windows Defender Firewall inbound rules for BOTH
/// Private and Public network profiles (critical for Mobile Hotspot adapters).
class WindowsFirewallService {
  static const String tcpRuleName = 'FlashBeam Inbound TCP';
  static const String udpRuleName = 'FlashBeam Inbound UDP';

  static String buildNetshCommands({
    int httpPort = AppConfig.defaultHttpPort,
    int udpPort = AppConfig.udpDiscoveryPort,
  }) {
    return 'netsh advfirewall firewall delete rule name="$tcpRuleName" *>\$null; '
        'netsh advfirewall firewall delete rule name="$udpRuleName" *>\$null; '
        'netsh advfirewall firewall add rule name="$tcpRuleName" dir=in action=allow protocol=TCP localport=$httpPort profile=private,public; '
        'netsh advfirewall firewall add rule name="$udpRuleName" dir=in action=allow protocol=UDP localport=$udpPort profile=private,public';
  }

  /// Encodes a PowerShell script as UTF-16LE Base64 for `-EncodedCommand`,
  /// eliminating all Windows/UAC quote-escaping issues.
  static String encodePowerShellUtf16Base64(String script) {
    final units = script.codeUnits;
    final bytes = Uint8List(units.length * 2);
    for (var i = 0; i < units.length; i++) {
      bytes[i * 2] = units[i] & 0xFF;
      bytes[i * 2 + 1] = (units[i] >> 8) & 0xFF;
    }
    return base64Encode(bytes);
  }

  static bool parseRulePresent(String stdoutText, String ruleName) {
    final lower = stdoutText.toLowerCase();
    return lower.contains(ruleName.toLowerCase()) &&
        !lower.contains('no rules match');
  }

  static Future<FirewallRuleStatus> checkStatus() async {
    if (kIsWeb || !Platform.isWindows) {
      return const FirewallRuleStatus(tcpAllowed: true, udpAllowed: true);
    }
    try {
      final tcpRes = await Process.run(
        'netsh',
        ['advfirewall', 'firewall', 'show', 'rule', 'name=$tcpRuleName'],
      );
      final udpRes = await Process.run(
        'netsh',
        ['advfirewall', 'firewall', 'show', 'rule', 'name=$udpRuleName'],
      );
      return FirewallRuleStatus(
        tcpAllowed: parseRulePresent('${tcpRes.stdout}', tcpRuleName),
        udpAllowed: parseRulePresent('${udpRes.stdout}', udpRuleName),
      );
    } catch (e) {
      return FirewallRuleStatus(
        tcpAllowed: false,
        udpAllowed: false,
        error: e.toString(),
      );
    }
  }

  /// Launches an elevated PowerShell prompt to create Private + Public inbound rules.
  static Future<bool> runElevatedSetup({
    int httpPort = AppConfig.defaultHttpPort,
    int udpPort = AppConfig.udpDiscoveryPort,
  }) async {
    if (kIsWeb || !Platform.isWindows) return false;
    final cmds = buildNetshCommands(httpPort: httpPort, udpPort: udpPort);
    final encoded = encodePowerShellUtf16Base64(cmds);
    final result = await Process.run(
      'powershell',
      [
        '-NoProfile',
        '-Command',
        "Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand','$encoded'",
      ],
    );
    return result.exitCode == 0;
  }
}

/// Settings card helping Windows users unblock Mobile Hotspot ("Public") networks.
class WindowsFirewallCard extends StatefulWidget {
  const WindowsFirewallCard({
    super.key,
    required this.httpPort,
  });

  final int httpPort;

  @override
  State<WindowsFirewallCard> createState() => _WindowsFirewallCardState();
}

class _WindowsFirewallCardState extends State<WindowsFirewallCard> {
  FirewallRuleStatus? _status;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _checking = true);
    final status = await WindowsFirewallService.checkStatus();
    if (mounted) {
      setState(() {
        _status = status;
        _checking = false;
      });
    }
  }

  Future<void> _allowAdmin() async {
    await WindowsFirewallService.runElevatedSetup(httpPort: widget.httpPort);
    await _refresh();
    if (!mounted) return;
    final ok = _status?.allConfigured ?? false;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Windows Firewall rules added for Private & Public networks!'
              : 'Firewall rules not active yet (UAC cancelled or blocked).',
        ),
      ),
    );
  }

  Future<void> _copyCommand() async {
    final cmd = WindowsFirewallService.buildNetshCommands(
      httpPort: widget.httpPort,
    );
    await Clipboard.setData(ClipboardData(text: cmd));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Copied elevated netsh firewall command')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final ok = status?.allConfigured ?? false;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  ok ? Icons.shield_rounded : Icons.gpp_maybe_rounded,
                  color: ok
                      ? FlashBeamTheme.accentEmerald
                      : FlashBeamTheme.accentAmber,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Windows Hotspot Firewall (Private & Public)',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Re-check Status',
                  onPressed: _checking ? null : _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              ok
                  ? 'Inbound TCP ${widget.httpPort} & UDP ${AppConfig.udpDiscoveryPort} are allowed on Private and Public profiles.'
                  : 'Windows often marks mobile hotspots as "Public" networks and blocks incoming ports. Allow FlashBeam on both Private & Public profiles.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _checking ? null : _allowAdmin,
                  icon: const Icon(Icons.admin_panel_settings_rounded, size: 18),
                  label: const Text('Allow Firewall (Admin)'),
                ),
                OutlinedButton.icon(
                  onPressed: _copyCommand,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy Admin Command'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
