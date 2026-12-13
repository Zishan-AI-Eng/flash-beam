import 'dart:convert';

/// Builds a zero-dependency local guest web app served directly by Windows PC
/// so any phone/laptop browser on the hotspot can send & download files without installing an app.
String buildWebShareHtml(String deviceName) {
  final escapedName = const HtmlEscape().convert(deviceName);
  return '''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>FlashBeam — $escapedName</title>
<style>
  :root { --bg:#0B0F17; --card:#192232; --surf:#131A26; --cyan:#00E5FF; --green:#22C55E; --text:#F1F5F9; --muted:#94A3B8; }
  * { box-sizing: border-box; font-family: system-ui, -apple-system, Segoe UI, sans-serif; }
  body { margin:0; background:var(--bg); color:var(--text); padding:16px; display:flex; justify-content:center; }
  .wrap { width:100%; max-width:560px; display:flex; flex-direction:column; gap:14px; }
  .card { background:var(--card); border:1px solid rgba(255,255,255,.08); border-radius:16px; padding:16px; }
  h1 { margin:0; font-size:20px; display:flex; align-items:center; gap:8px; }
  .bolt { color:var(--cyan); }
  .muted { color:var(--muted); font-size:13px; }
  input, button { font-size:15px; border-radius:10px; border:1px solid rgba(255,255,255,.14); padding:10px 12px; }
  input { background:var(--surf); color:var(--text); width:100%; }
  button { background:var(--cyan); color:#002028; font-weight:700; cursor:pointer; border:none; }
  button.sec { background:var(--surf); color:var(--text); border:1px solid rgba(255,255,255,.16); }
  .row { display:flex; gap:8px; align-items:center; }
  .drop { border:2px dashed rgba(0,229,255,.45); border-radius:14px; padding:24px; text-align:center; background:rgba(0,229,255,.05); cursor:pointer; }
  .item { background:var(--surf); border-radius:10px; padding:10px; margin-top:8px; }
  .bar { height:6px; background:#263147; border-radius:4px; overflow:hidden; margin-top:6px; }
  .fill { height:100%; width:0%; background:var(--cyan); transition:width .1s linear; }
  .hidden { display:none; }
</style>
</head>
<body>
<div class="wrap">
  <div class="card">
    <h1><span class="bolt">&#9889;</span> FlashBeam Guest Drop</h1>
    <div class="muted">Connected host: <b>$escapedName</b> (Offline Local Hotspot)</div>
  </div>

  <div id="pairCard" class="card">
    <div style="font-weight:700;margin-bottom:8px;">Enter 6-Digit PIN shown on PC</div>
    <div class="row">
      <input id="pinInput" type="number" placeholder="123456" maxlength="6" />
      <button onclick="pairPin()">Unlock</button>
    </div>
    <div id="pairErr" class="muted" style="color:#F87171;margin-top:6px;"></div>
  </div>

  <div id="mainArea" class="hidden" style="display:flex;flex-direction:column;gap:14px;">
    <div class="card">
      <div class="drop" onclick="document.getElementById('fileInput').click()"
           ondragover="event.preventDefault()"
           ondrop="event.preventDefault(); uploadFiles(event.dataTransfer.files);">
        <div style="font-weight:700;font-size:16px;">Tap to Select or Drop Files</div>
        <div class="muted" style="margin-top:4px;">Streams raw binary bytes directly to PC</div>
      </div>
      <input id="fileInput" type="file" multiple class="hidden" onchange="uploadFiles(this.files)" />
      <div id="uploads"></div>
    </div>

    <div class="card">
      <div class="row" style="justify-content:space-between;">
        <b>Files Shared from PC</b>
        <button class="sec" onclick="refreshOffers()" style="padding:6px 10px;font-size:13px;">Refresh</button>
      </div>
      <div id="offers" class="muted" style="margin-top:8px;">No files queued on PC yet.</div>
    </div>

    <div class="card">
      <div style="font-weight:700;margin-bottom:8px;">Send Text / Link to PC</div>
      <div class="row">
        <input id="clipInput" placeholder="Paste link or message..." />
        <button onclick="sendClip()">Send</button>
      </div>
      <div id="clipStatus" class="muted" style="margin-top:6px;"></div>
    </div>
  </div>
</div>
<script>
const TOKEN_KEY = 'fb_guest_token';
let token = sessionStorage.getItem(TOKEN_KEY) || '';
if (token) showMain();

function showMain() {
  document.getElementById('pairCard').classList.add('hidden');
  document.getElementById('mainArea').classList.remove('hidden');
  refreshOffers();
}

async function pairPin() {
  const pin = document.getElementById('pinInput').value.trim();
  const errEl = document.getElementById('pairErr');
  errEl.textContent = '';
  try {
    const res = await fetch('/api/v1/pair', {
      method: 'POST',
      headers: {'Content-Type':'application/json'},
      body: JSON.stringify({ deviceId: 'web-' + Math.random().toString(36).slice(2,10), deviceName: 'Browser Guest', platform: 'web', pin })
    });
    if (!res.ok) { errEl.textContent = 'Invalid PIN. Check the 6-digit PIN on PC.'; return; }
    const data = await res.json();
    token = data.token;
    sessionStorage.setItem(TOKEN_KEY, token);
    showMain();
  } catch (e) { errEl.textContent = 'Connection error: ' + e; }
}

function uploadFiles(fileList) {
  for (const file of fileList) sendOne(file);
}

function sendOne(file) {
  const box = document.createElement('div');
  box.className = 'item';
  box.innerHTML = '<div><b>' + file.name + '</b></div><div class="muted" id="st">Starting...</div><div class="bar"><div class="fill" id="fl"></div></div>';
  document.getElementById('uploads').prepend(box);
  const st = box.querySelector('#st'), fl = box.querySelector('#fl');
  const xhr = new XMLHttpRequest();
  const t0 = performance.now();
  xhr.open('POST', '/api/v1/upload', true);
  xhr.setRequestHeader('Content-Type', 'application/octet-stream');
  xhr.setRequestHeader('X-Session-Token', token);
  xhr.setRequestHeader('X-Transfer-Id', 'web-' + Date.now() + '-' + Math.random().toString(36).slice(2,7));
  xhr.setRequestHeader('X-File-Name', encodeURIComponent(file.name));
  xhr.setRequestHeader('X-Relative-Path', '');
  xhr.setRequestHeader('X-File-Size', String(file.size));
  xhr.setRequestHeader('X-Offset', '0');
  xhr.setRequestHeader('X-Device-Name', encodeURIComponent('Browser Guest'));
  xhr.upload.onprogress = (e) => {
    if (!e.lengthComputable) return;
    const pct = Math.round((e.loaded / e.total) * 100);
    const mbps = (e.loaded / (1024*1024)) / Math.max(0.05, (performance.now() - t0)/1000);
    fl.style.width = pct + '%';
    st.textContent = pct + '% • ' + mbps.toFixed(1) + ' MB/s';
  };
  xhr.onload = () => {
    fl.style.width = '100%';
    if (xhr.status === 200) { fl.style.background = 'var(--green)'; st.textContent = 'Sent!'; }
    else { st.textContent = 'Failed (' + xhr.status + ')'; }
  };
  xhr.onerror = () => { st.textContent = 'Network error'; };
  xhr.send(file);
}

async function refreshOffers() {
  const el = document.getElementById('offers');
  try {
    const res = await fetch('/api/v1/offers', { headers: { 'X-Session-Token': token } });
    if (res.status === 401) { sessionStorage.removeItem(TOKEN_KEY); location.reload(); return; }
    const data = await res.json();
    const files = data.files || [];
    if (!files.length) { el.textContent = 'No files queued on PC yet.'; return; }
    el.innerHTML = '';
    for (const f of files) {
      const row = document.createElement('div');
      row.className = 'item row';
      row.style.justifyContent = 'space-between';
      const url = '/api/v1/download/' + encodeURIComponent(f.fileId) + '?token=' + encodeURIComponent(token);
      row.innerHTML = '<div style="overflow:hidden;text-overflow:ellipsis;"><b>' + f.fileName + '</b><div class="muted">' + (f.fileSize/(1024*1024)).toFixed(2) + ' MB</div></div>' +
        '<a href="' + url + '" download="' + f.fileName + '"><button>Download</button></a>';
      el.appendChild(row);
    }
  } catch (e) { el.textContent = 'Unable to load PC files.'; }
}

async function sendClip() {
  const inp = document.getElementById('clipInput');
  const st = document.getElementById('clipStatus');
  const text = inp.value.trim();
  if (!text) return;
  const res = await fetch('/api/v1/clipboard', {
    method: 'POST',
    headers: { 'Content-Type':'application/json', 'X-Session-Token': token },
    body: JSON.stringify({ text, sourceDeviceName: 'Browser Guest' })
  });
  if (res.ok) { inp.value = ''; st.textContent = 'Sent to PC!'; }
  else { st.textContent = 'Send failed'; }
}
</script>
</body>
</html>''';
}
