param(
  [string]$LanAddress,
  [int]$Port = 8765,
  [string]$Version = '0.3.1 Web Preview'
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$appRoot = Join-Path $repoRoot 'app'
$flutter = Join-Path $appRoot '.devtools\flutter\bin\flutter.bat'
$flutterFallback = Join-Path $repoRoot '.devtools\flutter\bin\flutter.bat'
if (-not (Test-Path -LiteralPath $flutter)) { $flutter = $flutterFallback }
if (-not (Test-Path -LiteralPath $flutter)) {
  throw "Project-local Flutter was not found. Expected: $flutter"
}

function Test-PrivateLanIPv4([string]$Address) {
  $parsed = $null
  if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$parsed)) { return $false }
  if ($parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork) { return $false }
  $bytes = $parsed.GetAddressBytes()
  return ($bytes[0] -eq 10) -or
    ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) -or
    ($bytes[0] -eq 192 -and $bytes[1] -eq 168)
}

if ([string]::IsNullOrWhiteSpace($LanAddress)) {
  $candidates = @(
    Get-NetIPConfiguration -ErrorAction Stop |
      Where-Object { $_.NetAdapter.Status -eq 'Up' -and $_.IPv4DefaultGateway } |
      ForEach-Object { $_.IPv4Address.IPAddress } |
      Where-Object { Test-PrivateLanIPv4 $_ } |
      Sort-Object -Unique
  )
  if ($candidates.Count -ne 1) {
    $shown = if ($candidates.Count) { $candidates -join ', ' } else { 'none detected' }
    throw "Could not safely choose one private Wi-Fi/LAN address ($shown). Re-run with -LanAddress <your private Wi-Fi IPv4 address>. No firewall or network settings were changed."
  }
  $LanAddress = $candidates[0]
}
if (-not (Test-PrivateLanIPv4 $LanAddress)) {
  throw "'$LanAddress' is not an RFC1918 private IPv4 address. Choose a private Wi-Fi/LAN address; no public address will be served."
}
if ($Port -lt 1024 -or $Port -gt 65535) { throw 'Port must be between 1024 and 65535.' }

$url = "http://${LanAddress}:${Port}"
Push-Location $appRoot
try {
  Write-Host "StudyShift local preview: $url" -ForegroundColor Cyan
  Write-Host 'Private network only. Keep the iPad and this computer on the same Wi-Fi.'
  Write-Host 'No firewall rule is added. If Windows blocks access, allow Flutter only on the Private network when prompted.'
  Write-Host 'This is Flutter Web in Safari, not native iPad/iOS acceptance. Browser data uses a separate local database.'
  & $flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency check failed.' }
  Push-Location (Join-Path $appRoot 'tool')
  try {
    & (Join-Path (Split-Path -Parent $flutter) 'dart.bat') run print_web_preview_qr.dart $url
    if ($LASTEXITCODE -ne 0) { throw 'The QR code could not be generated.' }
  }
  finally {
    Pop-Location
  }
  & $flutter run -d web-server --web-hostname $LanAddress --web-port $Port `
    --dart-define=STUDYSHIFT_WEB_DEV=true `
    --dart-define=STUDYSHIFT_WEB_DATABASE_NAME=study_shift_local_preview `
    "--dart-define=STUDYSHIFT_WEB_VERSION=$Version"
  if ($LASTEXITCODE -ne 0) { throw 'Flutter Web preview server exited with an error.' }
}
finally {
  Pop-Location
}
