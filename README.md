# FlashBeam

**Ultra-fast, 100% offline local file transfer for Android 5 GHz Mobile Hotspot ↔ Windows PC** — built with a single Flutter codebase (`dart:io` raw binary streaming, zero RAM buffering, zero cloud, zero mobile data consumed).

---

## Key Features

- **5 GHz Hotspot Speed (Target 40–120+ MB/s):** Streams raw `application/octet-stream` payloads directly from `File.openRead()` into `dart:io` sockets (`IOSink.addStream`) with zero `multipart/form-data` overhead and zero whole-file RAM buffering (`readAsBytes()` is never used).
- **1-Server, 2-Way Control Architecture:** Windows PC runs the reliable embedded `HttpServer` + `WebSocketHub`; Android connects as the smart client:
  - **Mobile → PC (`POST /api/v1/upload`):** Pick files, photos/videos, folders, or share straight from Android's **System Share Menu** (`Gallery / Files → Share → FlashBeam`).
  - **PC → Mobile (`WS /api/v1/ws` + `GET /api/v1/download/:fileId`):** Drag & drop files or folders anywhere onto the Windows window to push instant alerts to your phone, which pulls them at full LAN speed.
  - **2-Way Clipboard & Link Sync:** Instant bidirectional text/URL sync over `/api/v1/ws`.
- **Parallel Batch Pool + Large-File Dedication:** Runs 3 concurrent streams (configurable 1–6) for photo/file batches while granting files >100 MB exclusive full-bandwidth throughput.
- **Byte-Offset Resume:** Interrupted uploads resume seamlessly from `.part` via `X-Offset`; interrupted downloads resume via HTTP `Range` (`206 Partial Content`).
- **Bulletproof Hotspot Discovery & Trust-Once Pairing:**
  - `NetworkInterfaceResolver` automatically filters virtual adapters (`vEthernet`, `WSL`, `Hyper-V`, `Docker`, `VMware`, `VirtualBox`, `Tailscale`, `Loopback`, `169.254.x.x`) and prioritizes hotspot/Wi-Fi subnets (`192.168.43.x`, `192.168.137.x`, `192.168.x.x`, `10.x.x.x`).
  - Dual UDP port `45454` beacon (subnet-directed broadcast + `255.255.255.255`).
  - Sub-second `LastHostProbe` (`/api/v1/ping`) fallback when an OEM blocks UDP on hotspot interfaces.
  - Instant QR code (`ip|port|pin|deviceId`) & 6-digit PIN / 1-tap PC approval issuing a persistent local token.
- **Native OS Polish:**
  - **Windows:** Drag & drop (`desktop_drop`), System Tray background receiver (`tray_manager` + `window_manager`), Launch on Startup (`--minimized`), native completion toast notifications, and one-click **Public + Private Firewall Helper**.
  - **Android:** System Share Intent receiver (`ACTION_SEND` / `ACTION_SEND_MULTIPLE`), Recent Photos & Videos 1-tap strip (`MediaStore`), `TransferForegroundService` (`WifiLock` + `WakeLock`), and scoped `MediaStore` saving to `Downloads/FlashBeam`.
- **v1.1 Power Upgrades:**
  - **Browser Guest Web Share:** Toggle **App QR / Browser** on PC to let any phone or laptop browser send/download files and text at `http://<PC-IP>:52525/` using the 6-digit PIN — zero app install needed.
  - **USB Cable Direct Mode:** Automatic USB Tethering (`RNDIS`) detection + Windows `adb reverse` bridge for 30–100+ MB/s wired transfers even on 2.4 GHz PCs.
  - **Auto-Resume & Batch Progress:** Transient network drops auto-resume from `.part`, with an overall batch progress bar & combined ETA.
  - **Auto Clipboard Watch:** Optional 2-way automatic clipboard sync with echo-loop suppression.
  - **Optional LAN Encryption (`HTTPS / WSS`):** 1-toggle self-signed TLS with SHA-256 certificate pinning in QR payloads for shared Wi-Fi networks.

---

## Maximum Speed Guide (5 GHz Mobile Hotspot)

1. On your Android phone, open **Settings → Network & internet → Hotspot & tethering → Wi-Fi hotspot**.
2. Set **AP Band** to **5 GHz** (instead of 2.4 GHz).
3. Connect your Windows PC to the phone's hotspot.
4. Launch **FlashBeam** on both devices and pair once via QR scan or auto-discovery.
   *(If a transfer >50 MB sustains below 12 MB/s, FlashBeam shows a subtle non-blocking hint reminding you to switch to 5 GHz.)*

---

## Windows Firewall Setup (CRITICAL for Hotspots)

Windows frequently classifies Android Mobile Hotspots as **"Public" networks**, blocking incoming TCP/UDP traffic by default.

- **In-App:** Open **Settings → Windows Hotspot Firewall → Allow Firewall (Admin)** to add inbound rules for TCP `52525` and UDP `45454` on **both Private and Public** profiles.
- **Manual Elevated PowerShell:**
  ```powershell
  netsh advfirewall firewall add rule name="FlashBeam Inbound TCP" dir=in action=allow protocol=TCP localport=52525 profile=private,public
  netsh advfirewall firewall add rule name="FlashBeam Inbound UDP" dir=in action=allow protocol=UDP localport=45454 profile=private,public
  ```

---

## Development & Build Instructions

### Prerequisites
- Flutter SDK (`stable`), Dart SDK (`>=3.14`)
- **Android builds:** JDK 17 + Android SDK (compileSdk 37, targetSdk 35, minSdk 24)
- **Windows builds:** Visual Studio with **Desktop development with C++** workload

### Verify & Test
```powershell
flutter pub get
flutter analyze
flutter test
```

### Build Releases
```powershell
# Android Release APK
flutter build apk --release

# Windows Release Executable
flutter build windows --release
```

---

## Documentation
- [Architecture Specification](docs/ARCHITECTURE.md)
- [Engineering Roadmap](docs/ROADMAP.md)
