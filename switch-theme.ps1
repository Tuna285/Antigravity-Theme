# ============================================================================
# Sync kanagawa-theme files into Antigravity resources and hot-reload via CDP
# Dong bo kanagawa-theme vao Antigravity va reload giao dien ngay qua CDP
# ============================================================================
param(
    [string]$Theme = "kanagawa"
)
$ErrorActionPreference = 'Stop'

$ThemeName = if ($Theme -and $Theme.EndsWith('-theme')) { $Theme } elseif ($Theme) { "$Theme-theme" } else { 'kanagawa-theme' }
$AppDir    = Join-Path $env:LOCALAPPDATA 'Programs\Antigravity'
$Resources = Join-Path $AppDir 'resources'

if (-not (Test-Path $Resources)) {
    Write-Host "[kanagawa] ERROR: Antigravity resources not found at $Resources / Khong tim thay thu muc resources." -ForegroundColor Red
    exit 1
}

$LocalSrc  = Join-Path $PSScriptRoot $ThemeName
$TargetDst = Join-Path $Resources $ThemeName

if (-not (Test-Path $LocalSrc)) {
    Write-Host "[kanagawa] ERROR: Theme folder not found at $LocalSrc / Khong tim thay thu muc theme." -ForegroundColor Red
    exit 1
}

Write-Host "[kanagawa] Syncing $ThemeName / Dang dong bo $ThemeName..." -ForegroundColor Cyan
if (Test-Path $TargetDst) {
    Remove-Item $TargetDst -Recurse -Force -Confirm:$false
}
New-Item -ItemType Directory -Path $TargetDst -Force | Out-Null
Get-ChildItem -Path $LocalSrc -Force | Where-Object { $_.Name -ne 'assets' } | Copy-Item -Destination $TargetDst -Recurse -Force

$ActiveConfig = @{ theme = $ThemeName } | ConvertTo-Json
$ActiveConfigPath = Join-Path $Resources 'active-theme.json'
[System.IO.File]::WriteAllText($ActiveConfigPath, $ActiveConfig, (New-Object System.Text.UTF8Encoding($false)))

$PortFile = Join-Path $env:APPDATA 'Antigravity\DevToolsActivePort'
$Reloaded = $false

if (Test-Path $PortFile) {
    try {
        $Port = (Get-Content $PortFile)[0].Trim()
        $NodeScript = @"
const http = require('http');
const crypto = require('crypto');

const timer = setTimeout(() => process.exit(1), 3000);
timer.unref();

function sendReloadRaw(wsUrl, done) {
  const u = new URL(wsUrl);
  const key = crypto.randomBytes(16).toString('base64');
  const req = http.request({
    hostname: u.hostname,
    port: u.port,
    path: u.pathname + u.search,
    headers: {
      Connection: 'Upgrade',
      Upgrade: 'websocket',
      'Sec-WebSocket-Key': key,
      'Sec-WebSocket-Version': '13',
    },
  });
  req.on('upgrade', (_res, socket) => {
    const payload = Buffer.from(JSON.stringify({ id: 1, method: 'Page.reload' }), 'utf8');
    const mask = crypto.randomBytes(4);
    const frame = Buffer.alloc(6 + payload.length);
    frame[0] = 0x81;
    frame[1] = 0x80 | payload.length;
    mask.copy(frame, 2);
    for (let i = 0; i < payload.length; i++) frame[6 + i] = payload[i] ^ mask[i & 3];
    socket.write(frame);
    setTimeout(() => { try { socket.end(); } catch {} done(true); }, 150);
  });
  req.on('error', () => done(false));
  req.end();
}

function sendReload(wsUrl, done) {
  if (typeof WebSocket === 'function') {
    const ws = new WebSocket(wsUrl);
    ws.onopen = () => {
      ws.send(JSON.stringify({ id: 1, method: 'Page.reload' }));
      setTimeout(() => { try { ws.close(); } catch {} done(true); }, 150);
    };
    ws.onerror = () => done(false);
    return;
  }
  sendReloadRaw(wsUrl, done);
}

http.get('http://127.0.0.1:$Port/json', (res) => {
  let data = '';
  res.on('data', chunk => data += chunk);
  res.on('end', () => {
    try {
      const list = JSON.parse(data);
      const pages = list.filter(x => x.type === 'page' && x.url && /^https?:/i.test(x.url) && x.webSocketDebuggerUrl);
      if (pages.length === 0) { process.exit(1); return; }
      let left = pages.length;
      let anyOk = false;
      for (const page of pages) {
        sendReload(page.webSocketDebuggerUrl, (ok) => {
          if (ok) anyOk = true;
          if (--left <= 0) process.exit(anyOk ? 0 : 1);
        });
      }
    } catch { process.exit(1); }
  });
}).on('error', () => process.exit(1));
"@
        $TempJs = Join-Path $env:TEMP ('kanagawa_hot_reload_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.js')
        [System.IO.File]::WriteAllText($TempJs, $NodeScript, (New-Object System.Text.UTF8Encoding($false)))
        try {
            $proc = Start-Process -FilePath 'node' -ArgumentList "`"$TempJs`"" -NoNewWindow -Wait -PassThru -ErrorAction SilentlyContinue
            if ($proc -and $proc.ExitCode -eq 0) { $Reloaded = $true }
        } finally {
            Remove-Item $TempJs -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

if ($Reloaded) {
    Write-Host "[kanagawa] Synced & hot-reloaded Antigravity! / Da dong bo va reload giao dien thanh cong!" -ForegroundColor Green
}
else {
    Write-Host "[kanagawa] Synced. Press Ctrl+R in Antigravity (or restart) to apply. / Da dong bo, hay bam Ctrl+R trong Antigravity de ap dung." -ForegroundColor Yellow
}
