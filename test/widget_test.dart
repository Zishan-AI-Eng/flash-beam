import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flash_beam/app/app.dart';
import 'package:flash_beam/app/providers.dart';
import 'package:flash_beam/core/config/app_config.dart';
import 'package:flash_beam/core/models/transfer_models.dart';
import 'package:flash_beam/features/send/transfer_widgets.dart';

class _StubFlashBeamNotifier extends FlashBeamNotifier {
  @override
  FlashBeamState build() {
    return const FlashBeamState(
      settings: AppSettings(
        deviceId: 'test-device-id',
        deviceName: 'Test-Workstation',
      ),
      isInitialized: true,
      isWindowsServerMode: true,
      serverRunning: true,
      activeIp: '192.168.43.10',
      boundPort: 52525,
      pairingPin: '123456',
    );
  }
}

void main() {
  testWidgets('TransferTaskCard renders telemetry, speed, ETA and controls',
      (tester) async {
    var paused = false;
    var cancelled = false;

    const task = TransferTask(
      transferId: 't1',
      fileName: '4k_drone_footage.mp4',
      relativePath: 'DCIM/Camera',
      totalBytes: 100 * 1024 * 1024,
      transferredBytes: 50 * 1024 * 1024,
      currentSpeedBps: 84.5 * 1024 * 1024,
      averageSpeedBps: 80.0 * 1024 * 1024,
      etaSeconds: 12,
      direction: TransferDirection.upload,
      status: TransferStatus.transferring,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransferTaskCard(
            task: task,
            onPause: () => paused = true,
            onCancel: () => cancelled = true,
          ),
        ),
      ),
    );

    expect(find.text('4k_drone_footage.mp4'), findsOneWidget);
    expect(find.text('84.5 MB/s'), findsOneWidget);
    expect(find.text('ETA 12s'), findsOneWidget);

    await tester.tap(find.byTooltip('Pause'));
    await tester.tap(find.byTooltip('Cancel'));
    expect(paused, isTrue);
    expect(cancelled, isTrue);
  });

  testWidgets('FiveGhzAdvisoryBanner renders hint and dismisses',
      (tester) async {
    var dismissed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FiveGhzAdvisoryBanner(onDismiss: () => dismissed = true),
        ),
      ),
    );

    expect(find.textContaining('5 GHz'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    expect(dismissed, isTrue);
  });

  testWidgets('BatchProgressHeader aggregates active batch progress',
      (tester) async {
    const t1 = TransferTask(
      transferId: 'b1',
      fileName: 'a.jpg',
      totalBytes: 1000,
      transferredBytes: 1000,
      direction: TransferDirection.upload,
      status: TransferStatus.completed,
    );
    const t2 = TransferTask(
      transferId: 'b2',
      fileName: 'b.jpg',
      totalBytes: 1000,
      transferredBytes: 500,
      currentSpeedBps: 25 * 1024 * 1024,
      direction: TransferDirection.upload,
      status: TransferStatus.transferring,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BatchProgressHeader(tasks: [t1, t2]),
        ),
      ),
    );

    expect(find.text('Batch Progress: 1 / 2 files'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.text('Total 25.0 MB/s'), findsOneWidget);
  });

  testWidgets('FlashBeamApp boots cleanly with adaptive dashboard',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          flashBeamProvider.overrideWith(_StubFlashBeamNotifier.new),
        ],
        child: const FlashBeamApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('FlashBeam'), findsOneWidget);
    expect(find.text('192.168.43.10:52525'), findsAtLeastNWidgets(1));
  });
}
