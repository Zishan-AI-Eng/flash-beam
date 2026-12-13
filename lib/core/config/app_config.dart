import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Network, streaming, and UI telemetry constants for FlashBeam.
class AppConfig {
  AppConfig._();

  static const String appName = 'FlashBeam';
  static const String appVersion = '1.1.0';

  /// Default embedded HTTP + WebSocket server port on Windows PC.
  static const int defaultHttpPort = 52525;

  /// UDP discovery broadcast & listener port.
  static const int udpDiscoveryPort = 45454;

  /// Default parallel batch transfer concurrency.
  static const int defaultConcurrency = 3;

  /// Files larger than this receive exclusive full-bandwidth queue priority.
  static const int largeFileThresholdBytes = 100 * 1024 * 1024;

  /// Minimum file size to evaluate for 5 GHz hotspot advisory.
  static const int fiveGhzAdvisoryFileSizeBytes = 50 * 1024 * 1024;

  /// Sustained speed threshold (12 MB/s) below which a 5 GHz hint is shown.
  static const double fiveGhzAdvisoryMinSpeedBytesPerSec = 12 * 1024 * 1024;

  /// Throttle interval for pushing live transfer telemetry to Riverpod/UI.
  static const int progressThrottleMs = 120;

  /// UDP discovery broadcast cadence.
  static const Duration udpBeaconInterval = Duration(milliseconds: 1500);

  /// Discovered peer expiry window if no beacons arrive.
  static const Duration peerExpiryDuration = Duration(seconds: 6);
}

/// Persisted application settings across Windows and Android.
class AppSettings {
  const AppSettings({
    required this.deviceId,
    required this.deviceName,
    this.serverPort = AppConfig.defaultHttpPort,
    this.saveDirectory = '',
    this.maxConcurrency = AppConfig.defaultConcurrency,
    this.autoAcceptTrusted = true,
    this.minimizeToTray = true,
    this.preferredAdapterIp,
    this.verifySha256 = false,
    this.darkMode = true,
    this.lastHostIp,
    this.lastHostPort,
    this.launchOnStartup = false,
    this.webShareEnabled = true,
    this.autoSyncClipboard = false,
    this.useTls = false,
    this.notifyOnComplete = true,
  });

  final String deviceId;
  final String deviceName;
  final int serverPort;
  final String saveDirectory;
  final int maxConcurrency;
  final bool autoAcceptTrusted;
  final bool minimizeToTray;
  final String? preferredAdapterIp;
  final bool verifySha256;
  final bool darkMode;
  final String? lastHostIp;
  final int? lastHostPort;
  final bool launchOnStartup;
  final bool webShareEnabled;
  final bool autoSyncClipboard;
  final bool useTls;
  final bool notifyOnComplete;

  AppSettings copyWith({
    String? deviceId,
    String? deviceName,
    int? serverPort,
    String? saveDirectory,
    int? maxConcurrency,
    bool? autoAcceptTrusted,
    bool? minimizeToTray,
    String? preferredAdapterIp,
    bool clearPreferredAdapterIp = false,
    bool? verifySha256,
    bool? darkMode,
    String? lastHostIp,
    bool clearLastHost = false,
    int? lastHostPort,
    bool? launchOnStartup,
    bool? webShareEnabled,
    bool? autoSyncClipboard,
    bool? useTls,
    bool? notifyOnComplete,
  }) {
    return AppSettings(
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      serverPort: serverPort ?? this.serverPort,
      saveDirectory: saveDirectory ?? this.saveDirectory,
      maxConcurrency: maxConcurrency ?? this.maxConcurrency,
      autoAcceptTrusted: autoAcceptTrusted ?? this.autoAcceptTrusted,
      minimizeToTray: minimizeToTray ?? this.minimizeToTray,
      preferredAdapterIp: clearPreferredAdapterIp
          ? null
          : (preferredAdapterIp ?? this.preferredAdapterIp),
      verifySha256: verifySha256 ?? this.verifySha256,
      darkMode: darkMode ?? this.darkMode,
      lastHostIp: clearLastHost ? null : (lastHostIp ?? this.lastHostIp),
      lastHostPort: clearLastHost ? null : (lastHostPort ?? this.lastHostPort),
      launchOnStartup: launchOnStartup ?? this.launchOnStartup,
      webShareEnabled: webShareEnabled ?? this.webShareEnabled,
      autoSyncClipboard: autoSyncClipboard ?? this.autoSyncClipboard,
      useTls: useTls ?? this.useTls,
      notifyOnComplete: notifyOnComplete ?? this.notifyOnComplete,
    );
  }
}

/// Loads and persists [AppSettings] in [SharedPreferences].
class SettingsRepository {
  SettingsRepository(this._prefs);

  final SharedPreferences _prefs;

  static const _kDeviceId = 'fb_device_id';
  static const _kDeviceName = 'fb_device_name';
  static const _kServerPort = 'fb_server_port';
  static const _kSaveDir = 'fb_save_dir';
  static const _kConcurrency = 'fb_max_concurrency';
  static const _kAutoAccept = 'fb_auto_accept_trusted';
  static const _kMinimizeTray = 'fb_minimize_to_tray';
  static const _kPreferredIp = 'fb_preferred_adapter_ip';
  static const _kVerifySha = 'fb_verify_sha256';
  static const _kDarkMode = 'fb_dark_mode';
  static const _kLastHostIp = 'fb_last_host_ip';
  static const _kLastHostPort = 'fb_last_host_port';
  static const _kLaunchOnStartup = 'fb_launch_on_startup';
  static const _kWebShareEnabled = 'fb_web_share_enabled';
  static const _kAutoSyncClipboard = 'fb_auto_sync_clipboard';
  static const _kUseTls = 'fb_use_tls';
  static const _kNotifyOnComplete = 'fb_notify_on_complete';

  Future<AppSettings> load({String defaultSaveDirectory = ''}) async {
    var deviceId = _prefs.getString(_kDeviceId);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = const Uuid().v4();
      await _prefs.setString(_kDeviceId, deviceId);
    }

    var deviceName = _prefs.getString(_kDeviceName);
    if (deviceName == null || deviceName.isEmpty) {
      deviceName = _defaultDeviceName();
      await _prefs.setString(_kDeviceName, deviceName);
    }

    final savedDir = _prefs.getString(_kSaveDir);
    final resolvedSaveDir =
        (savedDir != null && savedDir.isNotEmpty) ? savedDir : defaultSaveDirectory;

    return AppSettings(
      deviceId: deviceId,
      deviceName: deviceName,
      serverPort: _prefs.getInt(_kServerPort) ?? AppConfig.defaultHttpPort,
      saveDirectory: resolvedSaveDir,
      maxConcurrency:
          (_prefs.getInt(_kConcurrency) ?? AppConfig.defaultConcurrency)
              .clamp(1, 6),
      autoAcceptTrusted: _prefs.getBool(_kAutoAccept) ?? true,
      minimizeToTray: _prefs.getBool(_kMinimizeTray) ?? true,
      preferredAdapterIp: _prefs.getString(_kPreferredIp),
      verifySha256: _prefs.getBool(_kVerifySha) ?? false,
      darkMode: _prefs.getBool(_kDarkMode) ?? true,
      lastHostIp: _prefs.getString(_kLastHostIp),
      lastHostPort: _prefs.getInt(_kLastHostPort),
      launchOnStartup: _prefs.getBool(_kLaunchOnStartup) ?? false,
      webShareEnabled: _prefs.getBool(_kWebShareEnabled) ?? true,
      autoSyncClipboard: _prefs.getBool(_kAutoSyncClipboard) ?? false,
      useTls: _prefs.getBool(_kUseTls) ?? false,
      notifyOnComplete: _prefs.getBool(_kNotifyOnComplete) ?? true,
    );
  }

  Future<void> save(AppSettings settings) async {
    await _prefs.setString(_kDeviceId, settings.deviceId);
    await _prefs.setString(_kDeviceName, settings.deviceName);
    await _prefs.setInt(_kServerPort, settings.serverPort);
    await _prefs.setString(_kSaveDir, settings.saveDirectory);
    await _prefs.setInt(_kConcurrency, settings.maxConcurrency.clamp(1, 6));
    await _prefs.setBool(_kAutoAccept, settings.autoAcceptTrusted);
    await _prefs.setBool(_kMinimizeTray, settings.minimizeToTray);
    await _prefs.setBool(_kVerifySha, settings.verifySha256);
    await _prefs.setBool(_kDarkMode, settings.darkMode);
    await _prefs.setBool(_kLaunchOnStartup, settings.launchOnStartup);
    await _prefs.setBool(_kWebShareEnabled, settings.webShareEnabled);
    await _prefs.setBool(_kAutoSyncClipboard, settings.autoSyncClipboard);
    await _prefs.setBool(_kUseTls, settings.useTls);
    await _prefs.setBool(_kNotifyOnComplete, settings.notifyOnComplete);

    if (settings.preferredAdapterIp != null &&
        settings.preferredAdapterIp!.isNotEmpty) {
      await _prefs.setString(_kPreferredIp, settings.preferredAdapterIp!);
    } else {
      await _prefs.remove(_kPreferredIp);
    }

    if (settings.lastHostIp != null && settings.lastHostIp!.isNotEmpty) {
      await _prefs.setString(_kLastHostIp, settings.lastHostIp!);
      await _prefs.setInt(
        _kLastHostPort,
        settings.lastHostPort ?? AppConfig.defaultHttpPort,
      );
    } else {
      await _prefs.remove(_kLastHostIp);
      await _prefs.remove(_kLastHostPort);
    }
  }

  static String _defaultDeviceName() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty) return host;
    } catch (_) {
      // Fallback below if hostname lookup is unsupported.
    }
    if (Platform.isWindows) return 'Windows PC';
    if (Platform.isAndroid) return 'Android Phone';
    return 'FlashBeam Device';
  }
}
