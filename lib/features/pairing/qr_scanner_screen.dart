import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// QR pairing scanner on Android with manual QR payload input fallback on desktop/tests.
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final TextEditingController _manualController = TextEditingController();
  bool _handled = false;

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  void _submitCode(String raw) {
    if (_handled || raw.trim().isEmpty) return;
    _handled = true;
    Navigator.of(context).pop(raw.trim());
  }

  @override
  Widget build(BuildContext context) {
    final useCamera = !kIsWeb && Platform.isAndroid;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan PC QR Code')),
      body: useCamera
          ? Stack(
              children: [
                MobileScanner(
                  onDetect: (capture) {
                    for (final barcode in capture.barcodes) {
                      final val = barcode.rawValue;
                      if (val != null && val.isNotEmpty) {
                        _submitCode(val);
                        break;
                      }
                    }
                  },
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    color: Colors.black.withValues(alpha: 0.65),
                    child: const Text(
                      'Point camera at the QR code shown on your Windows FlashBeam screen.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ],
            )
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Camera QR scanning is available on Android. Paste a pairing payload (ip|port|pin|deviceId):',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _manualController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: '192.168.43.10|52525|123456|device-id',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => _submitCode(_manualController.text),
                    child: const Text('Pair'),
                  ),
                ],
              ),
            ),
    );
  }
}
