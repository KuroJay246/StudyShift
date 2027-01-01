<#
.SYNOPSIS
Compare the checked-out Stable version, GitHub Latest APK metadata and tagged
updater feed. Use -CheckPages to also gate clients using the older Pages feed.
This only reads public metadata. Run verify-release-download.ps1 separately
when a full download and byte-level check is needed.
#>
param([switch]$CheckPages)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-PublicJson([string]$Url) {
  $response = Invoke-WebRequest -Uri $Url -TimeoutSec 15 -UseBasicParsing -Headers @{
    'Cache-Control' = 'no-cache'
  }
  return $response.Content | ConvertFrom-Json
}

function Test-StableFeed($Manifest, [string]$Source, $Expected) {
  if (-not $Manifest.PSObject.Properties['githubStable'] -or $null -eq $Manifest.githubStable) {
    throw "$Source lacks githubStable. Legacy root version $($Manifest.version) cannot verify the GitHub release."
  }
  $stable = $Manifest.githubStable
  foreach ($key in $Expected.Keys) {
    if (-not $stable.PSObject.Properties[$key]) {
      throw "$Source has missing githubStable.$key"
    }
    $actual = $stable.$key
    # JSON integers vary between Windows PowerShell and PowerShell Core.
    $validType = if ($Expected[$key] -is [long]) {
      $actual -is [int] -or $actual -is [long]
    } else {
      $null -ne $actual -and $actual.GetType() -eq $Expected[$key].GetType()
    }
    if (-not $validType -or $actual -cne $Expected[$key]) {
      throw "$Source has missing or inconsistent githubStable.$key"
    }
  }
  Write-Output "PASS $Source $($stable.version)+$($stable.versionCode)"
}

$root = Split-Path -Parent $PSScriptRoot
$pubspec = Get-Content -Raw -LiteralPath (Join-Path $root 'app/pubspec.yaml')
if ($pubspec -notmatch '(?m)^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$') {
  throw 'Expected a Stable version and build number in app/pubspec.yaml.'
}
$version = $Matches[1]
$build = [long]$Matches[2]
$local = Get-Content -Raw -LiteralPath (Join-Path $root 'distribution-site/release.json') | ConvertFrom-Json
if ($local.signingCertificateSha256 -notmatch '^[a-fA-F0-9]{64}$') {
  throw 'Missing local signing certificate fingerprint.'
}

$repo = 'KuroJay246/StudyShift'
$latest = Get-PublicJson "https://api.github.com/repos/$repo/releases/latest"
if ($latest.draft -or $latest.prerelease -or $latest.tag_name -cne "v$version") {
  throw "GitHub Latest $($latest.tag_name) does not match checkout Stable v$version."
}
$name = 'app-personal-release.apk'
$apk = @($latest.assets | Where-Object { $_.name -ceq $name })
$url = "https://github.com/$repo/releases/download/v$version/$name"
if ($apk.Count -ne 1 -or $apk[0].state -ne 'uploaded' -or
    $apk[0].browser_download_url -cne $url -or $apk[0].size -le 0 -or
    $apk[0].digest -cnotmatch '^sha256:([0-9a-f]{64})$') {
  throw 'Expected one uploaded Stable APK with the official URL, size and SHA-256 digest.'
}
$expected = [ordered]@{
  schemaVersion = [long]2
  available = $true
  status = 'Stable release'
  version = $version
  versionCode = $build
  applicationId = 'app.shiftstudy.mobile'
  signingCertificateSha256 = $local.signingCertificateSha256
  apkUrl = $url
  apkSizeBytes = [long]$apk[0].size
  apkSha256 = $Matches[1]
}

Test-StableFeed $local 'Checkout' $expected
$tagged = Get-PublicJson "https://raw.githubusercontent.com/$repo/v$version/distribution-site/release.json"
Test-StableFeed $tagged 'GitHub tag' $expected
if ($CheckPages) {
  $pages = Get-PublicJson 'https://kurojay246.github.io/StudyShift/release.json'
  Test-StableFeed $pages 'GitHub Pages' $expected
}
