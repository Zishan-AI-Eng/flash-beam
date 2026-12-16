import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/config/app_config.dart';
import '../core/discovery/last_host_probe.dart';
import '../core/discovery/network_interface_resolver.dart';
import '../core/discovery/pairing_manager.dart';
import '../core/discovery/qr_pairing_payload.dart';
import '../core/discovery/udp_discovery.dart';
import '../core/models/device_info.dart';
import '../core/models/transfer_models.dart';
import '../core/models/ws_message.dart';
import '../core/network/flashbeam_client.dart';
import '../core/network/flashbeam_server.dart';
import '../core/network/outgoing_file_registry.dart';
import '../core/network/tls_certificate_service.dart';
import '../core/network/ws_client.dart';
import '../core/network/ws_hub.dart';
import '../core/platform/clipboard_watcher.dart';
import '../core/transfer/history_repository.dart';
import '../core/transfer/isolate_workers.dart';
import '../core/transfer/transfer_queue_manager.dart';

/// Provided in `main.dart` (or tests) before building `FlashBeamApp`.
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden');
});

/// Optional callback invoked when active transfer count transitions between 0 and >0.
typedef KeepaliveHook = Future<void> Function(bool active);

/// Optional callback invoked when a batch finishes transferring.
typedef BatchCompletedHook = Future<void> Function(
  int fileCount,
  int totalBytes,
);
/// Optional callback invoked when a downloaded file completes on Android to publish to MediaStore.
typedef DownloadPublishHook = Future<String> Function(
  String sourcePath,
  String fileName,
  String relativePath,
);

/// Central immutable UI state for FlashBeam across Windows and Android.
class FlashBeamState {
  const FlashBeamState({
    required this.settings,
    this.isInitialized = false,
    this.isWindowsServerMode = false,
    this.serverRunning = false,
    this.serverPaused = false,
    this.boundPort = AppConfig.defaultHttpPort,
    this.activeIp = '0.0.0.0',
    this.adapters = const [],
    this.pairingPin = '000000',
    this.trustedDevices = const [],
    this.connectedPeers = const [],
    this.pendingApprovals = const [],
    this.discoveredHosts = const [],
    this.activeHost,
    this.wsState = WsConnectionState.disconnected,
    this.tasks = const [],
    this.pendingOffers = const [],
    this.clipboardEntries = const [],
    this.history = const [],
    this.pendingSharedFiles = const [],
    this.tlsFingerprint,
    this.fiveGhzBannerDismissed = false,
    this.statusNotice,
  });

  final AppSettings settings;
  final bool isInitialized;
  final bool isWindowsServerMode;
  final bool serverRunning;
  final bool serverPaused;
  final int boundPort;
  final String activeIp;
  final List<NetworkInterfaceCandidate> adapters;
  final String pairingPin;
  final List<TrustedDevice> trustedDevices;
  final List<ConnectedPeer> connectedPeers;
  final List<PendingPairRequest> pendingApprovals;
  final List<DeviceInfo> discoveredHosts;
  final DeviceInfo? activeHost;
  final WsConnectionState wsState;
  final List<TransferTask> tasks;
  final List<OutgoingBatchOffer> pendingOffers;
  final List<ClipboardEntry> clipboardEntries;
  final List<TransferHistoryEntry> history;
  final List<String> pendingSharedFiles;
  final String? tlsFingerprint;
  final bool fiveGhzBannerDismissed;
  final String? statusNotice;

  bool get showFiveGhzBanner =>
      !fiveGhzBannerDismissed &&
      tasks.any((t) => t.showFiveGhzHint && t.status.isActive);

  int get activeTransferCount => tasks.where((t) => t.status.isActive).length;

  bool get isUsbActive => adapters.any((a) => a.ip == activeIp && a.isUsbTethering);

  String get qrPayloadString => QrPairingPayload(
        ip: activeIp,
        port: boundPort,
        pin: pairingPin,
        deviceId: settings.deviceId,
        deviceName: settings.deviceName,
        useTls: settings.useTls,
        tlsFingerprint: tlsFingerprint,
      ).encode();

  FlashBeamState copyWith({
    AppSettings? settings,
    bool? isInitialized,
    bool? isWindowsServerMode,
    bool? serverRunning,
    bool? serverPaused,
    int? boundPort,
    String? activeIp,
    List<NetworkInterfaceCandidate>? adapters,
    String? pairingPin,
    List<TrustedDevice>? trustedDevices,
    List<ConnectedPeer>? connectedPeers,
    List<PendingPairRequest>? pendingApprovals,
    List<DeviceInfo>? discoveredHosts,
    DeviceInfo? activeHost,
    bool clearActiveHost = false,
    WsConnectionState? wsState,
    List<TransferTask>? tasks,
    List<OutgoingBatchOffer>? pendingOffers,
    List<ClipboardEntry>? clipboardEntries,
    List<TransferHistoryEntry>? history,
    List<String>? pendingSharedFiles,
    String? tlsFingerprint,
    bool clearTlsFingerprint = false,
    bool? fiveGhzBannerDismissed,
    String? statusNotice,
    bool clearStatusNotice = false,
  }) {
    return FlashBeamState(
      settings: settings ?? this.settings,
      isInitialized: isInitialized ?? this.isInitialized,
      isWindowsServerMode: isWindowsServerMode ?? this.isWindowsServerMode,
      serverRunning: serverRunning ?? this.serverRunning,
      serverPaused: serverPaused ?? this.serverPaused,
      boundPort: boundPort ?? this.boundPort,
      activeIp: activeIp ?? this.activeIp,
      adapters: adapters ?? this.adapters,
      pairingPin: pairingPin ?? this.pairingPin,
      trustedDevices: trustedDevices ?? this.trustedDevices,
      connectedPeers: connectedPeers ?? this.connectedPeers,
      pendingApprovals: pendingApprovals ?? this.pendingApprovals,
      discoveredHosts: discoveredHosts ?? this.discoveredHosts,
      activeHost: clearActiveHost ? null : (activeHost ?? this.activeHost),
      wsState: wsState ?? this.wsState,
      tasks: tasks ?? this.tasks,
      pendingOffers: pendingOffers ?? this.pendingOffers,
      clipboardEntries: clipboardEntries ?? this.clipboardEntries,
      history: history ?? this.history,
      pendingSharedFiles: pendingSharedFiles ?? this.pendingSharedFiles,
      tlsFingerprint:
          clearTlsFingerprint ? null : (tlsFingerprint ?? this.tlsFingerprint),
      fiveGhzBannerDismissed:
          fiveGhzBannerDismissed ?? this.fiveGhzBannerDismissed,
      statusNotice:
          clearStatusNotice ? null : (statusNotice ?? this.statusNotice),
    );
  }
}

final flashBeamProvider =
    NotifierProvider<FlashBeamNotifier, FlashBeamState>(FlashBeamNotifier.new);

class FlashBeamNotifier extends Notifier<FlashBeamState> {
  late SettingsRepository _settingsRepo;
  late HistoryRepository _historyRepo;
  late PairingManager _pairingManager;
  late FlashBeamClient _client;
  late TransferQueueManager _queueManager;
  late OutgoingFileRegistry _outgoingRegistry;
  late WebSocketHub _wsHub;
  late WsClient _wsClient;
  late ClipboardWatcher _clipboardWatcher;
  FlashBeamServer? _server;
  UdpDiscoveryBroadcaster? _broadcaster;
  UdpDiscoveryListener? _listener;

  KeepaliveHook? onKeepaliveChanged;
  DownloadPublishHook? onDownloadCompletedPublish;
  BatchCompletedHook? onBatchCompleted;

  final Map<String, TransferTask> _serverTasks = {};
  final Map<String, TransferTask> _clientTasks = {};
  final Map<String, Completer<bool>> _approvalCompleters = {};
  final Set<String> _recordedHistoryIds = {};
  final Set<String> _batchCompletedIds = {};
  int _batchCompletedBytes = 0;
  bool _keepaliveActive = false;
  bool _disposed = false;

  @override
  FlashBeamState build() {
    final prefs = ref.read(sharedPreferencesProvider);
    _settingsRepo = SettingsRepository(prefs);
    _historyRepo = HistoryRepository(prefs);
    _pairingManager = PairingManager(prefs);
    _client = FlashBeamClient();
    _queueManager = TransferQueueManager(client: _client);
    _outgoingRegistry = OutgoingFileRegistry();
    _wsHub = WebSocketHub();
    _wsClient = WsClient(deviceId: 'init', deviceName: 'Device');
    _clipboardWatcher = ClipboardWatcher(
      onLocalClipboardChanged: sendClipboardText,
    );

    ref.onDispose(_disposeAll);

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    final initialState = FlashBeamState(
      settings: const AppSettings(deviceId: '', deviceName: 'FlashBeam'),
      isWindowsServerMode: isDesktop,
      pairingPin: _pairingManager.currentPin,
      trustedDevices: _pairingManager.trustedDevices,
      history: _historyRepo.load(),
    );

    // Kick off async initialization right after build returns.
    Future.microtask(_init);
    return initialState;
  }

  Future<void> _init() async {
    if (_disposed) return;
    final defaultDir = await _resolveDefaultSaveDir();
    final settings = await _settingsRepo.load(defaultSaveDirectory: defaultDir);
    _queueManager.setMaxConcurrency(settings.maxConcurrency);
    _wsClient = WsClient(
      deviceId: settings.deviceId,
      deviceName: settings.deviceName,
    );
    await _clipboardWatcher.setEnabled(settings.autoSyncClipboard);

    if (_disposed) return;
    state = state.copyWith(
      settings: settings,
      isInitialized: true,
      pairingPin: _pairingManager.currentPin,
      trustedDevices: _pairingManager.trustedDevices,
    );

    _queueManager.tasksStream.listen((tasks) {
      for (final t in tasks) {
        _clientTasks[t.transferId] = t;
      }
      _mergeAndEmitTasks();
    });

    _pairingManager.trustedStream.listen((trusted) {
      if (!_disposed) {
        state = state.copyWith(trustedDevices: trusted);
      }
    });

    if (state.isWindowsServerMode) {
      await _startDesktopAnchor(settings);
    } else {
      await _startMobileClient(settings);
    }
  }

  Future<String> _resolveDefaultSaveDir() async {
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) {
        final target = Directory(p.join(downloads.path, 'FlashBeam'));
        await target.create(recursive: true);
        return target.path;
      }
    } catch (_) {}
    final docs = await getApplicationDocumentsDirectory();
    final fallback = Directory(p.join(docs.path, 'FlashBeam'));
    await fallback.create(recursive: true);
    return fallback.path;
  }

  Future<void> _startDesktopAnchor(AppSettings settings) async {
    await refreshAdapters();

    _pairingManager.setApprovalCallback((req) async {
      final completer = Completer<bool>();
      _approvalCompleters[req.deviceId] = completer;
      state = state.copyWith(
        pendingApprovals: [...state.pendingApprovals, req],
      );
      return completer.future;
    });

    _wsHub.peersStream.listen((peers) {
      if (!_disposed) {
        state = state.copyWith(connectedPeers: peers);
      }
    });

    _wsHub.clipboardStream.listen((entry) {
      if (!_disposed) {
        _clipboardWatcher.recordRemoteClipboard(entry.text);
        if (state.settings.autoSyncClipboard) {
          Clipboard.setData(ClipboardData(text: entry.text));
        }
        state = state.copyWith(
          clipboardEntries: [entry, ...state.clipboardEntries].take(50).toList(),
        );
      }
    });

    TlsIdentity? tlsIdentity;
    if (settings.useTls) {
      tlsIdentity = await TlsCertificateService.loadOrGenerate(
        ref.read(sharedPreferencesProvider),
      );
    }

    _server = FlashBeamServer(
      deviceId: settings.deviceId,
      deviceName: settings.deviceName,
      saveDirectory: settings.saveDirectory,
      port: settings.serverPort,
      verifySha256: settings.verifySha256,
      webShareEnabled: settings.webShareEnabled,
      useTls: settings.useTls,
      securityContext: tlsIdentity?.toSecurityContext(),
      tlsFingerprint: tlsIdentity?.sha256Fingerprint,
      tokenValidator: _pairingManager.validateToken,
      pairHandler: (body) => _pairingManager.handleIncomingPair(
        body,
        serverDeviceId: settings.deviceId,
        serverDeviceName: settings.deviceName,
      ),
      downloadLookup: _outgoingRegistry.lookup,
      offersListProvider: () =>
          _outgoingRegistry.entries.map((e) => e.offer.toJson()).toList(),
      onHttpClipboardReceived: (text, senderName) {
        if (_disposed) return;
        _clipboardWatcher.recordRemoteClipboard(text);
        if (state.settings.autoSyncClipboard) {
          Clipboard.setData(ClipboardData(text: text));
        }
        final entry = ClipboardEntry(
          id: const Uuid().v4(),
          text: text,
          sourceDeviceName: senderName,
          isFromSelf: false,
          timestamp: DateTime.now(),
        );
        _wsHub.broadcastClipboard(text: text, sourceDeviceName: senderName);
        state = state.copyWith(
          clipboardEntries: [entry, ...state.clipboardEntries].take(50).toList(),
        );
      },
      wsUpgradeHandler: (req) => _wsHub.handleUpgrade(
        req,
        serverDeviceId: settings.deviceId,
        serverDeviceName: settings.deviceName,
      ),
    );

    _server!.taskUpdates.listen((task) {
      _serverTasks[task.transferId] = task;
      _mergeAndEmitTasks();
    });

    try {
      final bound = await _server!.start();
      _broadcaster = UdpDiscoveryBroadcaster(
        deviceId: settings.deviceId,
        deviceName: settings.deviceName,
        httpPort: bound,
        preferredAdapterIp: settings.preferredAdapterIp,
        useTls: settings.useTls,
        tlsFingerprint: tlsIdentity?.sha256Fingerprint,
        onPrimaryIpChanged: (_) => refreshAdapters(),
      );
      await _broadcaster!.start();
      if (!_disposed) {
        state = state.copyWith(
          serverRunning: true,
          serverPaused: false,
          boundPort: bound,
          activeIp: _broadcaster!.primaryIp ?? state.activeIp,
          tlsFingerprint: tlsIdentity?.sha256Fingerprint,
          clearTlsFingerprint: !settings.useTls,
        );
      }
    } catch (e) {
      if (!_disposed) {
        state = state.copyWith(
          serverRunning: false,
          statusNotice: 'Server bind warning: $e',
        );
      }
    }
  }

  Future<void> _startMobileClient(AppSettings settings) async {
    _wsClient.stateStream.listen((wsState) {
      if (!_disposed) {
        state = state.copyWith(wsState: wsState);
        if (wsState == WsConnectionState.connected) {
          _queueManager.resumeAllAutoPaused();
        }
      }
    });

    _wsClient.clipboardStream.listen((entry) {
      if (!_disposed) {
        _clipboardWatcher.recordRemoteClipboard(entry.text);
        if (state.settings.autoSyncClipboard) {
          Clipboard.setData(ClipboardData(text: entry.text));
        }
        state = state.copyWith(
          clipboardEntries: [entry, ...state.clipboardEntries].take(50).toList(),
        );
      }
    });

    _wsClient.outgoingOffers.listen((batch) {
      if (_disposed) return;
      if (state.settings.autoAcceptTrusted && state.activeHost != null) {
        acceptOutgoingOffer(batch);
      } else {
        state = state.copyWith(
          pendingOffers: [...state.pendingOffers, batch],
        );
      }
    });

    _listener = UdpDiscoveryListener(selfDeviceId: settings.deviceId);
    _listener!.peersStream.listen((peers) {
      if (_disposed) return;
      state = state.copyWith(discoveredHosts: peers);
      _autoConnectIfTrusted(peers);
    });
    try {
      await _listener!.start();
    } catch (_) {}

    // Sub-second LastHostProbe fallback even if OEM hotspot blocks UDP broadcasts.
    if (settings.lastHostIp != null && settings.lastHostIp!.isNotEmpty) {
      final found = await LastHostProbe(_client).probe(
        ip: settings.lastHostIp,
        port: settings.lastHostPort ?? AppConfig.defaultHttpPort,
      );
      if (found != null && !_disposed) {
        final merged = [
          found,
          ...state.discoveredHosts.where((d) => d.deviceId != found.deviceId),
        ];
        state = state.copyWith(discoveredHosts: merged);
        await _autoConnectIfTrusted(merged);
      }
    }
  }

  Future<void> _autoConnectIfTrusted(List<DeviceInfo> hosts) async {
    if (state.activeHost != null && state.wsState == WsConnectionState.connected) {
      return;
    }
    for (final host in hosts) {
      final token = _pairingManager.tokenForHost(host.deviceId);
      if (token != null && token.isNotEmpty) {
        await connectToHost(host, existingToken: token);
        return;
      }
    }
  }

  Future<void> refreshAdapters() async {
    try {
      final list = await NetworkInterfaceResolver.resolveInterfaces(
        preferredAdapterIp: state.settings.preferredAdapterIp,
      );
      final usable = list.where((c) => !c.isVirtual).toList();
      final primary = usable.isNotEmpty
          ? usable.first
          : (list.isNotEmpty ? list.first : null);
      if (!_disposed) {
        state = state.copyWith(
          adapters: list,
          activeIp: primary?.ip ?? '127.0.0.1',
        );
      }
    } catch (_) {}
  }

  Future<void> toggleServerPause() async {
    final srv = _server;
    if (srv == null) return;
    if (srv.isPaused) {
      srv.resumeAccepting();
      state = state.copyWith(serverPaused: false);
    } else {
      srv.pauseAccepting();
      state = state.copyWith(serverPaused: true);
    }
  }

  void rotatePin() {
    final nextPin = _pairingManager.rotatePin();
    state = state.copyWith(pairingPin: nextPin);
  }

  void resolvePendingApproval(String deviceId, bool approved) {
    final completer = _approvalCompleters.remove(deviceId);
    if (completer != null && !completer.isCompleted) {
      completer.complete(approved);
    }
    state = state.copyWith(
      pendingApprovals: state.pendingApprovals
          .where((r) => r.deviceId != deviceId)
          .toList(),
    );
  }

  Future<void> revokeTrustedDevice(String deviceId) async {
    await _pairingManager.revokeTrusted(deviceId);
  }

  /// Mobile: pairs (via PIN or PC approval prompt) and connects persistent WebSocket.
  Future<bool> pairAndConnect({
    required String ip,
    required int port,
    String? pin,
    bool useTls = false,
    String? tlsFingerprint,
  }) async {
    var effectiveTls = useTls;
    var effectiveFp = tlsFingerprint;
    var info = await _client.ping(
      host: ip.trim(),
      port: port,
      useTls: effectiveTls,
      tlsFingerprint: effectiveFp,
    );
    if (info == null && !effectiveTls) {
      // Fallback: if PC enabled LAN TLS and user typed IP manually without QR,
      // check TLS ping if no fingerprint pinning was provided? Wait: no unpinned fallback;
      // require QR/discovery when TLS is enabled!
      state = state.copyWith(
        statusNotice: 'Could not reach PC at $ip:$port. Check hotspot & Windows Firewall.',
      );
      return false;
    }
    if (info == null) {
      state = state.copyWith(
        statusNotice: 'Could not reach PC at $ip:$port. Check hotspot & Windows Firewall.',
      );
      return false;
    }

    effectiveTls = info.useTls;
    effectiveFp = info.tlsFingerprint ?? effectiveFp;

    final existingToken = _pairingManager.tokenForHost(info.deviceId);
    if (existingToken != null && (pin == null || pin.isEmpty)) {
      await connectToHost(info, existingToken: existingToken);
      return true;
    }

    final token = await _client.pair(
      host: info.ip,
      port: info.port,
      deviceId: state.settings.deviceId,
      deviceName: state.settings.deviceName,
      platform: Platform.operatingSystem,
      pin: pin,
      useTls: effectiveTls,
      tlsFingerprint: effectiveFp,
    );
    if (token == null) {
      state = state.copyWith(
        statusNotice: 'Pairing failed or was rejected by PC.',
      );
      return false;
    }

    await _pairingManager.saveClientToken(info.deviceId, token);
    await connectToHost(info, existingToken: token);
    return true;
  }

  Future<bool> pairFromQrString(String qrRaw) async {
    final parsed = QrPairingPayload.tryParse(qrRaw);
    if (parsed == null) {
      state = state.copyWith(statusNotice: 'Invalid FlashBeam QR code.');
      return false;
    }
    return pairAndConnect(
      ip: parsed.ip,
      port: parsed.port,
      pin: parsed.pin,
      useTls: parsed.useTls,
      tlsFingerprint: parsed.tlsFingerprint,
    );
  }

  Future<void> connectToHost(
    DeviceInfo host, {
    required String existingToken,
  }) async {
    final updatedSettings = state.settings.copyWith(
      lastHostIp: host.ip,
      lastHostPort: host.port,
    );
    await _settingsRepo.save(updatedSettings);
    state = state.copyWith(
      settings: updatedSettings,
      activeHost: host.copyWith(isTrusted: true, token: existingToken),
      clearStatusNotice: true,
    );
    await _wsClient.connect(
      host: host.ip,
      port: host.port,
      token: existingToken,
      useTls: host.useTls,
      tlsFingerprint: host.tlsFingerprint,
    );
    if (state.pendingSharedFiles.isNotEmpty) {
      final queued = List<String>.from(state.pendingSharedFiles);
      state = state.copyWith(pendingSharedFiles: const []);
      await sendPathsToPc(queued);
    }
  }

  Future<void> handleSharedFilesOrText({
    List<String> filePaths = const [],
    String? sharedText,
  }) async {
    if (sharedText != null && sharedText.trim().isNotEmpty) {
      sendClipboardText(sharedText.trim());
    }
    if (filePaths.isEmpty) return;
    if (state.activeHost != null && state.activeHost!.token != null) {
      final count = await sendPathsToPc(filePaths);
      state = state.copyWith(
        statusNotice: 'Sending $count shared file(s) to ${state.activeHost!.deviceName}.',
      );
    } else {
      state = state.copyWith(
        pendingSharedFiles: [...state.pendingSharedFiles, ...filePaths],
        statusNotice:
            '${filePaths.length} shared file(s) queued — connect to PC to start sending.',
      );
    }
  }

  Future<void> disconnectFromHost() async {
    await _wsClient.disconnect();
    state = state.copyWith(
      clearActiveHost: true,
      wsState: WsConnectionState.disconnected,
    );
  }

  /// Mobile -> PC: scans files/folders in Isolate and queues high-speed uploads.
  Future<int> sendPathsToPc(List<String> paths) async {
    final host = state.activeHost;
    final token = host?.token;
    if (host == null || token == null) {
      state = state.copyWith(statusNotice: 'Connect to a PC before sending.');
      return 0;
    }

    final scanned = await scanPathsInIsolate(paths);
    for (final item in scanned) {
      _queueManager.enqueueUpload(
        host: host.ip,
        port: host.port,
        file: File(item.absolutePath),
        fileSize: item.sizeBytes,
        fileName: item.fileName,
        relativePath: item.relativePath,
        deviceName: state.settings.deviceName,
        token: token,
        peerDeviceName: host.deviceName,
        verifySha256: state.settings.verifySha256,
        useTls: host.useTls,
        tlsFingerprint: host.tlsFingerprint,
      );
    }
    return scanned.length;
  }

  /// PC -> Mobile: registers dropped/picked files/folders and pushes offer over WebSocket.
  Future<int> pushLocalPathsToMobile(List<String> paths) async {
    if (paths.isEmpty) return 0;
    final batch = await _outgoingRegistry.registerPaths(
      paths: paths,
      senderName: state.settings.deviceName,
    );
    if (batch.files.isEmpty) return 0;
    _wsHub.broadcastOutgoingOffer(batch);
    if (state.connectedPeers.isEmpty) {
      state = state.copyWith(
        statusNotice:
            'Queued ${batch.files.length} item(s). Waiting for phone connection.',
      );
    }
    return batch.files.length;
  }

  void acceptOutgoingOffer(OutgoingBatchOffer batch) {
    final host = state.activeHost;
    final token = host?.token;
    if (host == null || token == null) return;

    _wsClient.sendOfferResponse(batchId: batch.batchId, accepted: true);
    state = state.copyWith(
      pendingOffers:
          state.pendingOffers.where((b) => b.batchId != batch.batchId).toList(),
    );

    for (final file in batch.files) {
      _queueManager.enqueueDownload(
        host: host.ip,
        port: host.port,
        fileId: file.fileId,
        fileName: file.fileName,
        saveDirectory: state.settings.saveDirectory,
        fileSize: file.fileSize,
        relativePath: file.relativePath,
        token: token,
        peerDeviceName: host.deviceName,
        useTls: host.useTls,
        tlsFingerprint: host.tlsFingerprint,
      );
    }
  }

  void declineOutgoingOffer(OutgoingBatchOffer batch) {
    _wsClient.sendOfferResponse(batchId: batch.batchId, accepted: false);
    state = state.copyWith(
      pendingOffers:
          state.pendingOffers.where((b) => b.batchId != batch.batchId).toList(),
    );
  }

  void sendClipboardText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final entry = ClipboardEntry(
      id: const Uuid().v4(),
      text: trimmed,
      sourceDeviceName: state.settings.deviceName,
      isFromSelf: true,
      timestamp: DateTime.now(),
    );
    if (state.isWindowsServerMode) {
      _wsHub.broadcastClipboard(
        text: trimmed,
        sourceDeviceName: state.settings.deviceName,
      );
    } else {
      _wsClient.sendClipboard(trimmed);
    }
    state = state.copyWith(
      clipboardEntries: [entry, ...state.clipboardEntries].take(50).toList(),
    );
  }

  Future<void> pasteAndSendClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) {
      sendClipboardText(text);
    }
  }

  void pauseTask(String transferId) {
    _queueManager.pauseTask(transferId);
  }

  void resumeTask(String transferId) {
    _queueManager.resumeTask(transferId);
  }

  void cancelTask(String transferId) {
    _queueManager.cancelTask(transferId);
    _server?.cancelTransfer(transferId);
  }

  void clearCompletedTasks() {
    _queueManager.clearCompleted();
    _clientTasks.removeWhere((_, t) => t.status.isTerminal);
    _serverTasks.removeWhere((_, t) => t.status.isTerminal);
    _mergeAndEmitTasks();
  }

  void dismissFiveGhzBanner() {
    state = state.copyWith(fiveGhzBannerDismissed: true);
  }

  void clearStatusNotice() {
    state = state.copyWith(clearStatusNotice: true);
  }

  Future<void> updateSettings(AppSettings updated) async {
    final tlsToggled = updated.useTls != state.settings.useTls;
    await _settingsRepo.save(updated);
    _queueManager.setMaxConcurrency(updated.maxConcurrency);
    _server?.saveDirectory = updated.saveDirectory;
    _server?.verifySha256 = updated.verifySha256;
    _server?.webShareEnabled = updated.webShareEnabled;
    _broadcaster?.preferredAdapterIp = updated.preferredAdapterIp;
    await _clipboardWatcher.setEnabled(updated.autoSyncClipboard);
    state = state.copyWith(settings: updated);
    if (state.isWindowsServerMode) {
      if (tlsToggled) {
        await _broadcaster?.stop();
        await _server?.dispose();
        _server = null;
        await _startDesktopAnchor(updated);
      } else {
        await refreshAdapters();
      }
    }
  }

  Future<void> openFile(String path) async {
    if (path.isEmpty) return;
    await OpenFilex.open(path);
  }

  Future<void> openFolder(String path) async {
    if (path.isEmpty) return;
    if (!kIsWeb && Platform.isWindows) {
      final isFile = await File(path).exists();
      if (isFile) {
        await Process.start('explorer.exe', ['/select,$path']);
      } else {
        await Process.start('explorer.exe', [path]);
      }
      return;
    }
    final parent = File(path).parent.path;
    await OpenFilex.open(parent);
  }

  Future<void> clearHistory() async {
    await _historyRepo.save(const []);
    state = state.copyWith(history: const []);
  }

  void _mergeAndEmitTasks() {
    if (_disposed) return;
    final merged = <String, TransferTask>{
      ..._serverTasks,
      ..._clientTasks,
    }.values.toList()
      ..sort((a, b) {
        final aAct = a.status.isActive ? 0 : 1;
        final bAct = b.status.isActive ? 0 : 1;
        if (aAct != bAct) return aAct.compareTo(bAct);
        final aTime = a.startedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.startedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });

    // Record terminal history entries & publish Android downloads once per transferId.
    for (final task in merged) {
      if (task.status == TransferStatus.completed &&
          !_batchCompletedIds.contains(task.transferId)) {
        _batchCompletedIds.add(task.transferId);
        _batchCompletedBytes += task.totalBytes;
      }
      if ((task.status == TransferStatus.completed ||
              task.status == TransferStatus.failed) &&
          !_recordedHistoryIds.contains(task.transferId)) {
        _recordedHistoryIds.add(task.transferId);
        _finalizeTaskSideEffects(task);
      }
    }

    final activeNow = merged.any((t) => t.status.isActive);
    if (activeNow != _keepaliveActive) {
      _keepaliveActive = activeNow;
      onKeepaliveChanged?.call(activeNow);
      if (!activeNow && _batchCompletedIds.isNotEmpty) {
        final count = _batchCompletedIds.length;
        final bytes = _batchCompletedBytes;
        _batchCompletedIds.clear();
        _batchCompletedBytes = 0;
        if (state.settings.notifyOnComplete) {
          onBatchCompleted?.call(count, bytes);
        }
      }
    }

    state = state.copyWith(tasks: merged);
  }

  Future<void> _finalizeTaskSideEffects(TransferTask task) async {
    var finalPath = task.localPath;
    if (task.status == TransferStatus.completed &&
        task.direction == TransferDirection.download &&
        !state.isWindowsServerMode &&
        onDownloadCompletedPublish != null &&
        finalPath.isNotEmpty) {
      try {
        finalPath = await onDownloadCompletedPublish!(
          finalPath,
          task.fileName,
          task.relativePath,
        );
      } catch (_) {}
    }

    final entry = TransferHistoryEntry(
      id: task.transferId,
      fileName: task.fileName,
      savedPath: finalPath,
      totalBytes: task.totalBytes,
      averageSpeedBps: task.averageSpeedBps,
      direction: task.direction,
      succeeded: task.status == TransferStatus.completed,
      peerDeviceName: task.peerDeviceName,
      timestamp: task.completedAt ?? DateTime.now(),
    );
    final nextHistory =
        [entry, ...state.history].take(HistoryRepository.maxEntries).toList();
    await _historyRepo.save(nextHistory);
    if (!_disposed) {
      state = state.copyWith(history: nextHistory);
    }
  }

  Future<void> _disposeAll() async {
    _disposed = true;
    await _clipboardWatcher.dispose();
    await _listener?.dispose();
    await _broadcaster?.stop();
    await _wsClient.dispose();
    await _wsHub.dispose();
    await _queueManager.dispose();
    _client.close(force: true);
    await _server?.dispose();
    await _pairingManager.dispose();
  }
}
