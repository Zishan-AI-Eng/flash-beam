<div align="center">

<img src="docs/assets/hero-banner.svg" alt="FlashBeam — Ultra-Fast Offline Hotspot & USB LAN File Transfer" width="100%" />

<br/><br/>

[![CI & Release Builds](https://img.shields.io/github/actions/workflow/status/Zishan-AI-Eng/flash-beam/ci.yml?branch=main&style=for-the-badge&logo=githubactions&logoColor=white&label=CI%20%26%20Release)](https://github.com/Zishan-AI-Eng/flash-beam/actions)
[![Latest Release](https://img.shields.io/github/v/release/Zishan-AI-Eng/flash-beam?include_prereleases&style=for-the-badge&logo=github&color=00E5FF&label=Release)](https://github.com/Zishan-AI-Eng/flash-beam/releases/tag/latest)
[![Downloads](https://img.shields.io/github/downloads/Zishan-AI-Eng/flash-beam/total?style=for-the-badge&color=22C55E)](https://github.com/Zishan-AI-Eng/flash-beam/releases/tag/latest)
[![Platforms](https://img.shields.io/badge/Platforms-Windows%2010%2F11%20%7C%20Android%207%2B-0EA5E9?style=for-the-badge&logo=flutter&logoColor=white)](#-download--quick-install)
[![Zero Cloud](https://img.shields.io/badge/Internet-0%20MB%20Offline%20LAN-10B981?style=for-the-badge)](#-architecture--zero-ram-engine)
[![Tests](https://img.shields.io/badge/Tests-30%2F30%20Passing-22C55E?style=for-the-badge&logo=dart&logoColor=white)](#-build-from-source)

<br/>

<p>
  <strong>Beam multi-gigabyte 4K videos, full photo folders, and instant clipboard snippets between Android &amp; Windows PC at 40–120+ MB/s — zero internet, zero cloud, zero RAM spikes.</strong>
</p>

<br/>

<a href="https://github.com/Zishan-AI-Eng/flash-beam/releases/latest/download/flashbeam-windows-x64.zip">
  <img src="https://img.shields.io/badge/Download%20for%20Windows%20(x64)-flashbeam--windows--x64.zip-0078D4?style=for-the-badge&logo=windows11&logoColor=white" height="40" alt="Download Windows x64" />
</a>
&nbsp;&nbsp;
<a href="https://github.com/Zishan-AI-Eng/flash-beam/releases/latest/download/flashbeam-android.apk">
  <img src="https://img.shields.io/badge/Download%20for%20Android-flashbeam--android.apk-16A34A?style=for-the-badge&logo=android&logoColor=white" height="40" alt="Download Android APK" />
</a>

</div>

<br/>

<img src="docs/assets/divider.svg" width="100%" alt="" />

## 🖥️ Interface Showcase

<div align="center">
  <img src="docs/assets/ui-showcase.svg" alt="FlashBeam Windows Desktop & Android Mobile Adaptive UI" width="100%" />
</div>

<br/>

## ⚡ Why FlashBeam?

Most cross-device sharing tools choke on `multipart/form-data` overhead, buffer large files into RAM, or break when Windows flags a mobile hotspot as a **Public** network. FlashBeam is engineered from first principles on pure `dart:io` sockets for raw hotspot & USB LAN throughput.

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🚀 Zero-RAM Binary Streaming</h3>
      <ul>
        <li><strong>Raw <code>application/octet-stream</code></strong> directly over <code>dart:io</code> sockets — zero multipart parsing overhead.</li>
        <li><strong>True streaming backpressure</strong> via <code>File.openRead()</code> → <code>IOSink.addStream()</code> (<code>readAsBytes()</code> is never used).</li>
        <li><strong>3× Parallel Batch Pool</strong> for photo folders + exclusive full-bandwidth slot for files <code>&gt;100 MB</code>.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>🔁 Bulletproof Resume &amp; Recovery</h3>
      <ul>
        <li><strong>Byte-offset <code>.part</code> resume</strong> on uploads (<code>X-Offset</code>) and HTTP <code>206 Partial Content</code> <code>Range</code> resume on downloads.</li>
        <li><strong>Network-drop auto-resume</strong> with exponential backoff and automatic trigger on WebSocket reconnect.</li>
        <li><strong>Batch Progress Bar</strong> with live tabular MB/s, overall ETA, and <strong>5 GHz hotspot advisory</strong>.</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>🌐 Browser Guest Share &amp; Clipboard</h3>
      <ul>
        <li><strong>No app on a friend's phone?</strong> Toggle <strong>App QR / Browser</strong> on PC and open <code>http://&lt;PC-IP&gt;:52525/</code> in any browser.</li>
        <li><strong>2-Way Clipboard &amp; Link Sync</strong> over persistent WebSockets (<code>/api/v1/ws</code>).</li>
        <li><strong>Optional Auto-Sync Clipboard</strong> watcher with built-in echo-loop suppression.</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>🔌 Hotspot, USB LAN &amp; Native OS</h3>
      <ul>
        <li><strong>USB Cable Direct Mode:</strong> Auto-prioritizes Android USB Tethering (<code>RNDIS</code>) + built-in <code>adb reverse</code> helper for 30–100+ MB/s without 5 GHz Wi-Fi.</li>
        <li><strong>Windows Polish:</strong> Drag &amp; drop, System Tray background mode, Launch on Startup (<code>--minimized</code>), completion toast, and 1-click <strong>Private/Public Firewall Helper</strong>.</li>
        <li><strong>Android Polish:</strong> Share menu (<code>Gallery → Share → FlashBeam</code>), Recent Media Strip, <code>WifiLock</code>/<code>WakeLock</code> service, and <code>Downloads/FlashBeam</code> scoped storage.</li>
      </ul>
    </td>
  </tr>
</table>

<br/>

## 📊 Throughput Profile

<div align="center">
  <img src="docs/assets/speed-comparison.svg" alt="FlashBeam Transfer Speed Comparison" width="100%" />
</div>

<br/>

## 🏗️ Architecture & Zero-RAM Engine

Android aggressively kills background servers when the screen locks, while Windows runs servers reliably in the background. FlashBeam uses a **1-Server, 2-Way Control** model anchored on Windows PC:

<div align="center">
  <img src="docs/assets/architecture-flow.svg" alt="FlashBeam 1-Server 2-Way Control Architecture" width="100%" />
</div>

<details>
<summary><strong>📡 Click to expand HTTP &amp; WebSocket API Contract + Discovery Strategy</strong></summary>

| Endpoint | Method / Protocol | Purpose |
| :--- | :--- | :--- |
| `/` &amp; `/web` | `GET` (HTML5) | PIN-protected Browser Guest Web Drop UI |
| `/api/v1/ping` | `GET` (JSON) | Sub-second health probe &amp; TLS capability check |
| `/api/v1/pair` | `POST` (JSON) | 6-digit PIN or 1-tap PC approval → 32-byte `X-Session-Token` |
| `/api/v1/upload/status` | `GET` (JSON) | Queries `.part` received byte length for resume |
| `/api/v1/upload` | `POST` (`octet-stream`) | Raw binary upload stream (`X-Transfer-Id`, `X-Offset`, `X-Sha256`) |
| `/api/v1/download/:fileId` | `GET` (`octet-stream`) | PC → Mobile pull with HTTP `Range` (`206 Partial Content`) |
| `/api/v1/offers` | `GET` (JSON) | Lists queued PC outgoing files for Browser Guest |
| `/api/v1/clipboard` | `POST` (JSON) | Sends clipboard text from Browser Guest to PC + WS peers |
| `/api/v1/ws` | `WebSocket` (JSON) | Real-time `outgoing_offer`, `clipboard_sync`, heartbeat &amp; cancel |

- **Smart Adapter Resolver:** Automatically filters virtual/tunnel interfaces (`vEthernet`, `WSL`, `Hyper-V`, `Docker`, `VMware`, `VirtualBox`, `Tailscale`, `169.254.x.x`) and ranks `USB Tethering (RNDIS)` → `Hotspot (192.168.43.x / 192.168.137.x)` → `Wi-Fi`.
- **Dual UDP Beacon (`45454`):** Broadcasts every `1.5s` to both subnet-directed broadcast (`a.b.c.255`) and `255.255.255.255`, backed up by `LastHostProbe` and QR pairing.
- **Optional LAN TLS (`HTTPS / WSS`):** 1-toggle self-signed 2048-bit RSA certificate generated in a background `Isolate`, pinned by exact SHA-256 DER fingerprint inside the QR payload.

</details>

<br/>

<img src="docs/assets/divider.svg" width="100%" alt="" />

## 🚀 Download &amp; Quick Install

### 1. Windows PC Setup
1. Download **[`flashbeam-windows-x64.zip`](https://github.com/Zishan-AI-Eng/flash-beam/releases/latest/download/flashbeam-windows-x64.zip)** and extract it to any folder.
2. Run **`flash_beam.exe`**.
3. **One-time Firewall Setup (Important):** Open **Settings → Windows Hotspot Firewall → Allow Firewall (Admin)** and click **Yes**.  
   *(Windows routinely classifies mobile hotspots as **Public** networks and blocks incoming ports unless both Private &amp; Public rules exist.)*

<details>
<summary><strong>🛡️ Manual Elevated PowerShell Firewall Commands (Optional)</strong></summary>

```powershell
netsh advfirewall firewall add rule name="FlashBeam Inbound TCP" dir=in action=allow protocol=TCP localport=52525 profile=private,public
netsh advfirewall firewall add rule name="FlashBeam Inbound UDP" dir=in action=allow protocol=UDP localport=45454 profile=private,public
```

</details>

### 2. Android Phone Setup
1. Download and install **[`flashbeam-android.apk`](https://github.com/Zishan-AI-Eng/flash-beam/releases/latest/download/flashbeam-android.apk)**.
2. Choose your fastest offline transport:
   - **5 GHz Hotspot (Recommended Wireless):** Turn on Android **Mobile Hotspot → AP Band → 5 GHz**, connect PC, and scan the PC QR code once.
   - **2.4 GHz PC? Use USB Tethering (30–100+ MB/s):** Plug in a USB cable, turn **Mobile Data OFF**, enable **USB Tethering** on Android (or tap **Detect USB / Enable ADB Bridge** in PC Settings), and pair instantly with zero Wi-Fi bottleneck!

<br/>

## 🛠️ Build from Source

<details>
<summary><strong>Click to expand Prerequisites, Project Layout &amp; Build Commands</strong></summary>

### Prerequisites
- **Flutter SDK:** `stable` (`>=3.50`, Dart `>=3.14`)
- **Android Builds:** JDK 17 + Android SDK (`compileSdk 37`, `targetSdk 35`, `minSdk 24`)
- **Windows Builds:** Visual Studio with **Desktop development with C++** workload

### Verify &amp; Build
```powershell
flutter pub get
flutter analyze
flutter test --reporter expanded

# Release builds
flutter build apk --release
flutter build windows --release
```

### Project Structure
```text
lib/
  app/                  # Material 3 Dark/Light theme, Riverpod v3 providers, adaptive shells
  core/
    config/             # Ports, thresholds, persisted AppSettings
    discovery/          # NetworkInterfaceResolver, UDP beacon/listener, QR, LastHostProbe, Pairing
    models/             # DeviceInfo, TransferTask, TransferHistoryEntry, WsMessage
    network/            # FlashBeamServer, FlashBeamClient, TlsCertificateService, WebSocketHub/WsClient, WebShare
    platform/           # Windows tray/startup/toast/firewall/ADB & Android share/media/keepalive/storage
    transfer/           # ByteCountingTransformer, SpeedMeter, PathSanitizer, Isolate workers, QueueManager
  features/
    home/               # Windows 2-pane dashboard & Android mobile dashboard
    send/               # TransferTaskCard, BatchProgressHeader, FiveGhzAdvisoryBanner, RecentMediaStrip
    receive/            # IncomingOfferCard for PC -> Mobile batches
    pairing/            # App/Browser QR card, QR scanner, PIN approval & USB quick connect
    clipboard/          # 2-way text sync + auto clipboard toggle
    history/            # Transfer history with Open File / Open Folder
    settings/           # Save folder, concurrency, adapter selector, TLS, startup, firewall & USB helpers
docs/
  ARCHITECTURE.md       # Deep system & protocol specification
  ROADMAP.md            # Phased delivery checklist (Phases 0–7)
```

</details>

<br/>

<div align="center">

📖 **[System Architecture](docs/ARCHITECTURE.md)** &nbsp;•&nbsp; 🗺️ **[Engineering Roadmap](docs/ROADMAP.md)** &nbsp;•&nbsp; 📦 **[Latest Releases](https://github.com/Zishan-AI-Eng/flash-beam/releases/tag/latest)**

<sub>Built with Flutter, Riverpod, and pure <code>dart:io</code> sockets for zero-compromise offline LAN transfers.</sub>

</div>
