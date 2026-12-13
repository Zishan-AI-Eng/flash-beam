import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/config/app_config.dart';
import '../../core/discovery/pairing_manager.dart';
import 'qr_scanner_screen.dart';

/// PC QR & PIN display / pending approval view, or Mobile discovery & manual pairing view.
class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key});

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final _ipController = TextEditingController();
  final _portController =
      TextEditingController(text: '${AppConfig.defaultHttpPort}');
  final _pinController = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _ipController.dispose();
    _portController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _pairManually() async {
    final ip = _ipController.text.trim();
    final port =
        int.tryParse(_portController.text.trim()) ?? AppConfig.defaultHttpPort;
    final pin = _pinController.text.trim();
    if (ip.isEmpty) return;
    setState(() => _busy = true);
    await ref
        .read(flashBeamProvider.notifier)
        .pairAndConnect(ip: ip, port: port, pin: pin);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _scanQr() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerScreen()),
    );
    if (result != null && result.isNotEmpty && mounted) {
      setState(() => _busy = true);
      await ref.read(flashBeamProvider.notifier).pairFromQrString(result);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(flashBeamProvider);
    final notifier = ref.read(flashBeamProvider.notifier);

    if (state.isWindowsServerMode) {
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (state.pendingApprovals.isNotEmpty) ...[
            for (final req in state.pendingApprovals)
              _PendingApprovalBanner(
                request: req,
                onApprove: () =>
                    notifier.resolvePendingApproval(req.deviceId, true),
                onDeny: () =>
                    notifier.resolvePendingApproval(req.deviceId, false),
              ),
            const SizedBox(height: 12),
          ],
          PcQrPairingCard(state: state, onRotatePin: notifier.rotatePin),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Trusted Devices (${state.trustedDevices.length})',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (state.trustedDevices.isEmpty)
                    const Text('No mobile devices paired yet.'),
                  for (final device in state.trustedDevices)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.smartphone_rounded),
                      title: Text(device.deviceName),
                      subtitle: Text('ID: ${device.deviceId.substring(0, 8)}...'),
                      trailing: TextButton(
                        onPressed: () =>
                            notifier.revokeTrustedDevice(device.deviceId),
                        child: const Text('Revoke'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : _scanQr,
                icon: const Icon(Icons.qr_code_scanner_rounded),
                label: const Text('Scan PC QR'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _busy
                    ? null
                    : () {
                        _ipController.text = '127.0.0.1';
                        _portController.text = '${AppConfig.defaultHttpPort}';
                        _pairManually();
                      },
                icon: const Icon(Icons.usb_rounded),
                label: const Text('USB Cable'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'Discovered PCs (${state.discoveredHosts.length})',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (state.discoveredHosts.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Listening on UDP ${AppConfig.udpDiscoveryPort}... Ensure Mobile Hotspot is active and Windows Firewall allows Private & Public ports ${AppConfig.defaultHttpPort} & ${AppConfig.udpDiscoveryPort}.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        for (final host in state.discoveredHosts)
          Card(
            child: ListTile(
              leading: const Icon(Icons.computer_rounded),
              title: Text(host.deviceName),
              subtitle: Text('${host.ip}:${host.port}'),
              trailing: FilledButton(
                onPressed: _busy
                    ? null
                    : () {
                        _ipController.text = host.ip;
                        _portController.text = '${host.port}';
                        _pairManually();
                      },
                child: Text(
                  state.activeHost?.deviceId == host.deviceId
                      ? 'Connected'
                      : 'Connect',
                ),
              ),
            ),
          ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Manual IP / PIN Pair',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _ipController,
                        decoration: const InputDecoration(
                          labelText: 'PC IP Address',
                          hintText: '192.168.43.10',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 1,
                      child: TextField(
                        controller: _portController,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Port',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '6-Digit PIN (optional for 1-tap PC prompt)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _pairManually,
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Pair & Connect'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class PcQrPairingCard extends StatefulWidget {
  const PcQrPairingCard({
    super.key,
    required this.state,
    required this.onRotatePin,
  });

  final FlashBeamState state;
  final VoidCallback onRotatePin;

  @override
  State<PcQrPairingCard> createState() => _PcQrPairingCardState();
}

class _PcQrPairingCardState extends State<PcQrPairingCard> {
  bool _browserMode = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final scheme = Theme.of(context).colorScheme;
    final schemePrefix = state.settings.useTls ? 'https' : 'http';
    final browserUrl = '$schemePrefix://${state.activeIp}:${state.boundPort}/';
    final qrData = _browserMode ? browserUrl : state.qrPayloadString;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (state.settings.useTls)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      Icons.lock_rounded,
                      size: 18,
                      color: FlashBeamTheme.accentEmerald,
                    ),
                  ),
                Text(
                  _browserMode ? 'Browser Guest Share' : 'Scan to Pair App',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ],
            ),
            if (state.settings.webShareEnabled) ...[
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment<bool>(
                    value: false,
                    icon: Icon(Icons.phone_android_rounded, size: 16),
                    label: Text('App QR'),
                  ),
                  ButtonSegment<bool>(
                    value: true,
                    icon: Icon(Icons.public_rounded, size: 16),
                    label: Text('Browser'),
                  ),
                ],
                selected: {_browserMode},
                onSelectionChanged: (sel) =>
                    setState(() => _browserMode = sel.first),
              ),
            ],
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: QrImageView(
                data: qrData,
                version: QrVersions.auto,
                size: 168,
              ),
            ),
            const SizedBox(height: 12),
            ActionChip(
              avatar: Icon(
                _browserMode ? Icons.open_in_browser_rounded : Icons.wifi_rounded,
                size: 16,
                color: scheme.primary,
              ),
              label: Text(
                _browserMode
                    ? browserUrl
                    : '${state.activeIp}:${state.boundPort}',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    )
                    .merge(FlashBeamTheme.tabularDigits),
              ),
              onPressed: () {
                Clipboard.setData(
                  ClipboardData(
                    text: _browserMode
                        ? browserUrl
                        : '${state.activeIp}:${state.boundPort}',
                  ),
                );
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Copied to clipboard'),
                    duration: Duration(seconds: 1),
                  ),
                );
              },
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'PIN: ${state.pairingPin}',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(letterSpacing: 3, fontWeight: FontWeight.w700)
                      .merge(FlashBeamTheme.tabularDigits),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Rotate PIN',
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  onPressed: widget.onRotatePin,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingApprovalBanner extends StatelessWidget {
  const _PendingApprovalBanner({
    required this.request,
    required this.onApprove,
    required this.onDeny,
  });

  final PendingPairRequest request;
  final VoidCallback onApprove;
  final VoidCallback onDeny;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: FlashBeamTheme.accentAmber.withValues(alpha: 0.16),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const Icon(Icons.phonelink_lock_rounded,
                color: FlashBeamTheme.accentAmber),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '${request.deviceName} wants to pair with this PC.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(onPressed: onDeny, child: const Text('Deny')),
            const SizedBox(width: 8),
            FilledButton(onPressed: onApprove, child: const Text('Approve')),
          ],
        ),
      ),
    );
  }
}
