param(
  [Parameter(Mandatory = $true)]
  [string]$ManifestPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$manifestFile = (Resolve-Path -LiteralPath $ManifestPath).Path
$release = Get-Content -LiteralPath $manifestFile -Raw | ConvertFrom-Json
function Test-ApkDownload($release, [bool]$gitHubAsset) {
  if ($release.schemaVersion -ne 2 -or $release.applicationId -ne 'app.shiftstudy.mobile') {
    throw 'The release manifest has an unexpected schema or package identity.'
  }
  if ($release.available -ne $true -or $release.status -ne 'Stable release') {
    throw 'Only an approved, available Stable release may be published.'
  }
  if ($release.apkSizeBytes -le 0 -or $release.apkSha256 -notmatch '^[0-9a-fA-F]{64}$') {
    throw 'The release manifest is missing a valid APK size or SHA-256 checksum.'
  }

  $apkUri = [Uri]$release.apkUrl
  if ($gitHubAsset) {
    $expected = "https://github.com/KuroJay246/StudyShift/releases/download/v$($release.version)/app-personal-release.apk"
    if ($release.version -notmatch '^\d+\.\d+\.\d+$' -or $release.apkUrl -cne $expected) {
      throw 'The GitHub APK must match the official Stable release tag.'
    }
  } elseif ($apkUri.Scheme -ne 'https' -or $apkUri.Host -ne 'drive.usercontent.google.com') {
    throw 'The release APK URL is not the approved HTTPS Drive download endpoint.'
  }

  $client = [System.Net.Http.HttpClient]::new()
  $client.Timeout = [TimeSpan]::FromMinutes(5)
  $response = $null
  $stream = $null
  $hasher = $null
  try {
    $response = $client.GetAsync(
      $apkUri,
      [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead
    ).GetAwaiter().GetResult()
    if (-not $response.IsSuccessStatusCode) {
      throw "Anonymous APK download returned HTTP $([int]$response.StatusCode)."
    }

    $stream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
    $hasher = [System.Security.Cryptography.IncrementalHash]::CreateHash(
      [System.Security.Cryptography.HashAlgorithmName]::SHA256
    )
    $buffer = New-Object byte[] 65536
    $firstBytes = New-Object byte[] 4
    [long]$total = 0
    while (($read = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
      if ($total -lt 4) {
        $copyCount = [Math]::Min($read, [int](4 - $total))
        [Array]::Copy($buffer, 0, $firstBytes, [int]$total, $copyCount)
      }
      $hasher.AppendData($buffer, 0, $read)
      $total += $read
      if ($total -gt [long]$release.apkSizeBytes) {
        throw 'Anonymous download exceeded the manifest APK size; refusing to publish.'
      }
    }
    if ($firstBytes[0] -ne 0x50 -or $firstBytes[1] -ne 0x4b -or
        $firstBytes[2] -ne 0x03 -or $firstBytes[3] -ne 0x04) {
      throw 'Anonymous download did not return APK/ZIP bytes.'
    }
    if ($total -ne [long]$release.apkSizeBytes) {
      throw "Anonymous download size $total did not match the manifest."
    }
    $actualSha256 = [Convert]::ToHexString($hasher.GetHashAndReset())
    if ($actualSha256 -ne $release.apkSha256.ToUpperInvariant()) {
      throw 'Anonymous download SHA-256 did not match the manifest.'
    }
    Write-Output "Verified anonymous StudyShift $($release.version) APK: $total bytes, SHA-256 $actualSha256"
  } finally {
    if ($null -ne $stream) { $stream.Dispose() }
    if ($null -ne $response) { $response.Dispose() }
    if ($null -ne $hasher) { $hasher.Dispose() }
    $client.Dispose()
  }
}

if ($release.PSObject.Properties['githubStable']) {
  $stable = $release.githubStable
  if ($stable.signingCertificateSha256 -ne $release.signingCertificateSha256 -or
      $stable.signingCertificateSha256 -notmatch '^[0-9a-fA-F]{64}$' -or
      ($stable.versionCode -eq $release.versionCode -and
       ($stable.apkSha256 -ne $release.apkSha256 -or $stable.version -ne $release.version))) {
    throw 'The GitHub and Drive releases contain conflicting signing or build metadata.'
  }
  Test-ApkDownload $stable $true
}
Test-ApkDownload $release $false
