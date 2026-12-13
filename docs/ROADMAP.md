# FlashBeam — Engineering Roadmap

**Goal:** Ultra-fast, 100% offline local file transfer app for **Android 5 GHz Mobile Hotspot ↔ Windows PC** (40–120+ MB/s raw binary streaming, zero RAM buffering, zero internet required).

---

## Phase 0 — Init & Living Docs
- [x] Verify environment, GitHub remote, and install Flutter, JDK 17, and Android SDK toolchain
- [x] Initialize Flutter project (`--platforms=windows,android`, app name `FlashBeam`)
- [x] Configure `pubspec.yaml` dependencies and strict `.gitignore`
- [x] Scaffold `lib/app/`, `lib/core/`, `lib/features/`, and `docs/` directories
- [x] Author `docs/ROADMAP.md` and `docs/ARCHITECTURE.md`
- [x] Run `flutter analyze` & `flutter test`, commit & push Phase 0

## Phase 1 — High-Speed Core Transfer Engine
- [x] Implement `AppConfig`, `AppSettings`, `SettingsRepository`, `DeviceInfo`, `TransferTask`, and `TransferHistoryEntry`
- [x] Implement zero-copy `ByteCountingTransformer`, `CancellationToken`, and `SpeedMeter` (120 ms UI throttle + 5 GHz advisory trigger)
- [x] Implement `Isolate.run` workers for recursive folder scanning and streaming SHA-256 verification
- [x] Implement `PathSanitizer` (UTF-8 decode, traversal guard, collision-safe filenames)
- [x] Implement pure `dart:io` `FlashBeamServer` (`GET /api/v1/ping`, `GET /api/v1/upload/status`, `POST /api/v1/upload` with raw binary streaming into `.part` + atomic rename)
- [x] Implement pure `dart:io` `FlashBeamClient` streaming upload with byte-offset `.part` resume
- [x] Implement `TransferQueueManager` (default 3 parallel streams, dedicated full-bandwidth slot for files > 100 MB)
- [x] Add automated unit & loopback throughput/resume/concurrency tests; pass `flutter analyze` & `flutter test`; commit & push

## Phase 2 — Hotspot Discovery & Trust-Once Pairing
- [x] Implement `NetworkInterfaceResolver` (exclude/deprioritize virtual adapters, prioritize hotspot subnets `192.168.43.x`/`192.168.137.x`, compute subnet broadcast, manual adapter override)
- [x] Implement dual UDP port `45454` broadcast beacon (`1.5s`) and listener (`6s` TTL)
- [x] Implement `LastHostProbe` sub-second `/api/v1/ping` reconnect fallback
- [x] Implement `QrPairingPayload` (`ip|port|pin|deviceId`) encoder & parser
- [x] Implement `PairingManager` (6-digit PIN, one-tap PC approval callback, 32-byte secure session token, trusted devices persistence)
- [x] Wire `POST /api/v1/pair` and `X-Session-Token` enforcement on server & client
- [x] Add discovery, QR, PIN, and pairing loopback tests; pass `flutter analyze` & `flutter test`; commit & push

## Phase 3 — Two-Way WebSocket Hub, PC→Mobile Pull & Clipboard Sync
- [x] Implement `WsMessage`, `OutgoingBatchOffer`, `OutgoingFileOffer`, and `ClipboardEntry` models
- [x] Implement `OutgoingFileRegistry` for PC → Mobile queued files & folders
- [x] Implement PC `WebSocketHub` (`/api/v1/ws`) and Mobile `WsClient` (exponential backoff reconnect & heartbeat)
- [x] Implement `GET /api/v1/download/:fileId` with HTTP `Range` (`206 Partial Content`) raw binary streaming
- [x] Implement `FlashBeamClient.downloadFile` with `.part` `Range` resume & cancellation
- [x] Add loopback WebSocket clipboard sync, PC → Mobile pull, and `Range` resume tests; pass `flutter analyze` & `flutter test`; commit & push

## Phase 4 — Adaptive Material 3 UI & Live Telemetry
- [x] Implement Material 3 Dark (default) & Light themes with tabular numeric typography
- [x] Implement Riverpod controllers (`FlashBeamController`, `HistoryRepository`) coordinating server/client/queue/clipboard
- [x] Build Windows 2-pane dashboard (Server status, Hotspot IP:Port, Drop zone, Live transfers, QR & PIN, Quick clipboard, Approval prompt)
- [x] Build Android mobile dashboard (Connection card, Discovered PCs, Send Files/Media/Folder CTAs, Incoming offer banner)
- [x] Build reusable `TransferTaskCard` (MB/s, avg MB/s, ETA, pause/resume/cancel) & `FiveGhzAdvisoryBanner`
- [x] Build Pairing & QR Scanner screens (`qr_flutter` on PC, `mobile_scanner` on Android + manual fallback)
- [x] Build 2-way Clipboard Sync, History (Open File / Open Folder), and Settings screens
- [x] Add widget tests; pass `flutter analyze` & `flutter test`; commit & push

## Phase 5 — Native OS Polish (Windows & Android)
- [x] Integrate Windows Drag & Drop (`desktop_drop`) for files and recursive folders
- [x] Integrate Windows System Tray (`tray_manager` + `window_manager`: Open, Open Downloads, Pause/Resume Server, Quit)
- [x] Implement Windows Firewall Helper (`netsh advfirewall` inspection + elevated Private/Public rule creation)
- [x] Configure Android `AndroidManifest.xml` (`usesCleartextTraffic`, `ACTION_SEND`, `ACTION_SEND_MULTIPLE`, foreground service, wake/wifi/storage permissions)
- [x] Implement native Kotlin `MainActivity` channels for streaming `content://` Share Intents, MediaStore `Downloads/FlashBeam` scoped storage, and `TransferForegroundService` (`WifiLock` + `WakeLock`)
- [x] Wire Dart `AndroidShareService`, `TransferKeepaliveService`, and `StorageService`
- [x] Add platform service unit tests; pass `flutter analyze` & `flutter test`; commit & push

## Phase 6 — Verification, Release Builds, CI & README
- [x] Pass full `flutter analyze` and `flutter test --reporter expanded`
- [x] Verify local Android release APK build (`flutter build apk --release`)
- [x] Verify Windows release build workflow & add `.github/workflows/ci.yml` for Windows + Android release builds
- [x] Write comprehensive `README.md` (5 GHz hotspot guide, Windows Public Firewall setup, Share sheet usage, build instructions)
- [x] Final commit & push to GitHub

## Phase 7 (v1.1) — Power Features & Polish
- [x] Custom FlashBeam app & system tray icons (Windows `.ico` + Android adaptive/launcher PNGs)
- [x] Windows Launch on Startup (`--minimized` to tray) & native completion toast notifications
- [x] Overall Batch Progress header (combined progress bar, combined MB/s, batch ETA)
- [x] Browser Guest Web Share mode (`GET /`, `/api/v1/offers`, `/api/v1/clipboard`, PIN-protected HTML5 uploader/downloader + Browser QR toggle)
- [x] Optional Auto-Sync Clipboard Watcher with echo-loop suppression
- [x] Network-drop Auto-Resume in `TransferQueueManager` (exponential backoff + WS reconnect trigger)
- [x] USB Cable Direct Mode (USB Tethering RNDIS auto-priority + Windows ADB reverse helper + Android 1-tap USB button)
- [x] Android Recent Photos & Videos quick-send strip (`MediaStore` thumbnails + zero-RAM URI streaming)
- [x] Optional Pinned Self-Signed LAN TLS (`HTTPS` / `WSS` with SHA-256 certificate pinning)
