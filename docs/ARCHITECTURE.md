# FlashBeam — System Architecture

## 1. Design Philosophy & Network Topology

FlashBeam is engineered specifically for **Android 5 GHz Mobile Hotspot ↔ Windows PC** local transfers where:
- There is **no internet** and **no cloud relay**.
- Android acts as the Wi-Fi AP/gateway (`192.168.43.1` or OEM equivalent) and aggressively suspends background server sockets when screen-off or backgrounded.
- Windows PC runs background sockets reliably and serves as the **Network Anchor**.

### 1-Server, 2-Way Control Model
```text
+-----------------------------------+            5 GHz Hotspot LAN            +-----------------------------------+
|         Windows PC (Anchor)       |  <====== POST /api/v1/upload =========  |       Android Mobile (Client)     |
|                                   |          (Raw Binary Stream)            |                                   |
|  - dart:io HttpServer (:52525)    |                                         |  - dart:io HttpClient             |
|  - WebSocketHub (/api/v1/ws)      |  ======= WS: outgoing_offer =========>  |  - Persistent WsClient            |
|  - UdpDiscoveryBroadcaster(:45454)|  <====== GET /api/v1/download/:id ====  |  - UdpDiscoveryListener (:45454)  |
|  - OutgoingFileRegistry           |          (HTTP Range Resume)            |  - LastHostProbe (/api/v1/ping)   |
|  - PairingManager (PIN + Tokens)  |  <====== WS: clipboard_sync =========>  |  - Share Intent Receiver          |
+-----------------------------------+                                         +-----------------------------------+
```

---

## 2. HTTP & WebSocket API Contract (`/api/v1`)

All endpoints run over local LAN HTTP/WebSocket on the configured server port (default `52525`).

### Public Discovery & Pairing Endpoints
- **`GET /api/v1/ping`**
  - Returns `200 OK` JSON:
    ```json
    {
      "app": "FlashBeam",
      "version": "1.0.0",
      "deviceId": "<uuid>",
      "deviceName": "<hostname>",
      "platform": "windows"
    }
    ```
- **`POST /api/v1/pair`**
  - Request JSON: `{ "deviceId": "...", "deviceName": "...", "platform": "android", "pin": "123456" }`
  - If `pin` matches the active 6-digit PC PIN (or interactive PC "Approve Device" prompt accepts), issues a 32-byte cryptographically random `token` (`Random.secure()`), persists the `TrustedDevice`, and returns `200 OK` `{ "token": "...", "deviceId": "...", "deviceName": "..." }`.
  - Invalid PIN or rejected prompt returns `403 Forbidden`.

### Authenticated Endpoints (`X-Session-Token` header or `?token=` query)
- **`GET /api/v1/upload/status?transferId=<id>`**
  - Checks `<saveDir>/.flashbeam_tmp/<transferId>.part` (or sanitized target `.part`) and returns `{ "transferId": "...", "receivedBytes": <int> }`.
- **`POST /api/v1/upload`**
  - **Content-Type:** `application/octet-stream` (raw binary body — zero `multipart/form-data` overhead).
  - **Headers:**
    - `X-Session-Token`: paired device token
    - `X-Transfer-Id`: UUID for `.part` resume correlation
    - `X-File-Name`: UTF-8 percent-encoded file name
    - `X-Relative-Path`: UTF-8 percent-encoded optional folder subpath
    - `X-File-Size`: total file size in bytes
    - `X-Offset`: starting byte offset (`0` for new transfer, `> 0` for resume)
    - `X-Sha256`: optional hex digest for post-transfer verification
  - Streams `HttpRequest` directly to `<target>.part` via `IOSink.addStream(...)`. If `X-Offset` mismatches the `.part` file length, returns `409 Conflict` with `{ "receivedBytes": <actual> }`. Atomically renames `.part` to collision-safe destination path upon exact byte completion.
- **`GET /api/v1/download/:fileId`**
  - Resolves `fileId` in `OutgoingFileRegistry`.
  - Supports HTTP `Range: bytes=<start>-<end?>` (`206 Partial Content`, `Content-Range`, `Accept-Ranges: bytes`).
  - Streams `File.openRead(start, end + 1)` directly to `HttpResponse` with `bufferOutput = false`.
- **`GET /api/v1/ws?token=<token>`**
  - Upgrades to persistent bidirectional WebSocket frame channel (`WebSocketTransformer.upgrade`).
  - JSON Envelope: `{ "type": "<event>", "id": "<uuid>", "timestamp": <epochMs>, "payload": { ... } }`
  - Message types:
    - `hello` — peer identification
    - `outgoing_offer` — PC → Mobile batch of `[{ fileId, fileName, relativePath, fileSize }]`
    - `offer_response` — Mobile → PC accept/decline for `batchId`
    - `clipboard_sync` — bidirectional instant text/link payload
    - `transfer_cancel` — cooperative cancellation notice
    - `ping` / `pong` — connection keepalive

---

## 3. Maximum Throughput & Zero-RAM-Buffering Protocol

1. **Zero Whole-File RAM Buffering:** `readAsBytes()` is strictly forbidden on transfer paths. Uploads and downloads pipe `Stream<List<int>>` (`File.openRead` / `HttpRequest` / `HttpClientResponse`) directly through a pass-through `ByteCountingTransformer` into `IOSink.addStream` / `HttpClientRequest.addStream` with `bufferOutput = false`, preserving native TCP backpressure.
2. **Parallel Batch Pool:** `TransferQueueManager` executes up to `maxConcurrency` (default **3**) concurrent transfers for multi-file batches. Any single file larger than **100 MB** acquires an exclusive dedicated slot so multiple large files do not contend on disk/TCP queues.
3. **Byte-Offset Resume:** Interrupted uploads leave `.part` files intact and query `/api/v1/upload/status` before resuming from `X-Offset`. Interrupted downloads inspect local `.part` byte length and send HTTP `Range: bytes=<offset>-`.
4. **UI Frame Discipline (60+ FPS):** `SpeedMeter` throttles UI progress updates to **120 ms** intervals using a rolling 2-second speed window.
5. **Background Isolates:** Recursive directory walking (`scanPathsInIsolate`) and optional streaming SHA-256 verification (`computeFileSha256InIsolate`) run inside `Isolate.run`.
6. **5 GHz Hotspot Advisory:** If a transfer larger than **50 MB** runs for at least 5 seconds (10+ MB transferred) with rolling speed below **12 MB/s**, the UI surfaces a subtle, dismissible advisory recommending switching the Android hotspot AP band to **5 GHz**.

---

## 4. Bulletproof Mobile Hotspot Discovery Strategy

1. **`NetworkInterfaceResolver` (Windows):** Inspects `NetworkInterface.list(type: InternetAddressType.IPv4)`, excludes/deprioritizes virtual/tunnel adapters (`vEthernet`, `WSL`, `Hyper-V`, `Docker`, `VMware`, `VirtualBox`, `Tailscale`, `ZeroTier`, `Loopback`, `169.254.x.x`), and prioritizes active hotspot/LAN interfaces (`192.168.43.x`, `192.168.137.x`, `192.168.x.x`, `10.x.x.x`), with manual override in Settings.
2. **Dual UDP Beacon (`45454`):** PC broadcasts every `1.5s` to **both** the subnet-directed broadcast (`a.b.c.255`) and `255.255.255.255`.
3. **Instant Last-Host Reconnect:** Android caches `lastHostIp`/`lastHostPort` and fires a `1.5s` `LastHostProbe` (`GET /api/v1/ping`) immediately on startup to bypass OEM hotspot multicast/UDP filtering.
4. **QR Code Pairing:** PC displays `ip|port|pin|deviceId` (with optional encoded name) as a scannable QR code for zero-typing instant pairing.

---

## 5. Native OS Integration

- **Windows:**
  - `desktop_drop` window-wide drag-and-drop for files and folders.
  - `tray_manager` + `window_manager` minimize-to-tray background receiver.
  - `WindowsFirewallService`: checks and adds inbound TCP (`52525`) + UDP (`45454`) rules on **both Private and Public** profiles via elevated `netsh advfirewall`, preventing Windows from blocking mobile hotspot connections classified as "Public" networks.
- **Android:**
  - `ACTION_SEND` & `ACTION_SEND_MULTIPLE` filters in `AndroidManifest.xml` handled via streaming Kotlin `MethodChannel("com.flashbeam/share_intent")` (`content://` URIs streamed directly to cache without loading into RAM).
  - `TransferForegroundService` acquiring `WifiLock` (`WIFI_MODE_FULL_LOW_LATENCY` / `HIGH_PERF`) + partial `WakeLock` + `wakelock_plus` during active transfers.
  - Scoped storage publishing via Kotlin `MethodChannel("com.flashbeam/storage")` into `MediaStore.Downloads/FlashBeam` on Android 10+.

---

## 6. Directory Structure

```text
lib/
  app/                  # Material 3 theme, Riverpod providers, adaptive shells
  core/
    config/             # Ports, constants, persisted AppSettings
    discovery/          # NetworkInterfaceResolver, UDP beacon/listener, QR, LastHostProbe, PairingManager
    models/             # DeviceInfo, TrustedDevice, TransferTask, TransferHistoryEntry, WsMessage
    network/            # FlashBeamServer, FlashBeamClient, OutgoingFileRegistry, WebSocketHub, WsClient
    platform/           # Windows tray/firewall & Android share/keepalive/storage services
    transfer/           # ByteCountingTransformer, SpeedMeter, PathSanitizer, Isolate workers, QueueManager
  features/
    home/               # Windows 2-pane dashboard & Android mobile dashboard
    send/               # TransferTaskCard, FiveGhzAdvisoryBanner, pickers
    receive/            # IncomingOfferSheet for PC -> Mobile batches
    pairing/            # PairingScreen, QrScannerScreen, approval dialog
    clipboard/          # 2-way text & link sync panel
    history/            # Transfer history with Open File / Open Folder
    settings/           # Save folder, concurrency, adapter selector, trusted devices, Firewall helper
docs/
  ROADMAP.md
  ARCHITECTURE.md
```
