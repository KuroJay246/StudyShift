param([ValidateSet('Replace','Merge')][string]$Mode = 'Replace')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$qa = Join-Path $root "app\build\qa\backup-process-death-$Mode"
New-Item -ItemType Directory -Force -Path $qa | Out-Null
$database = Join-Path $qa 'synthetic-restore.sqlite'
$barrier = Join-Path $qa 'restore-active.txt'
$worker = 'test/support/backup_restore_process_death_worker.dart'
$flutter = Join-Path $root '.devtools\flutter\bin\flutter.bat'
$env:STUDYSHIFT_RESTORE_CRASH_DATABASE = $database
$env:STUDYSHIFT_RESTORE_CRASH_BARRIER = $barrier

foreach ($path in @($database, "$database-wal", "$database-shm", $barrier)) {
  if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
}

Push-Location (Join-Path $root 'app')
try {
  $env:STUDYSHIFT_RESTORE_PROCESS_MODE = 'seed'
  & $flutter test --no-pub $worker
  if ($LASTEXITCODE -ne 0) { throw 'Synthetic seed failed.' }

  $env:STUDYSHIFT_RESTORE_PROCESS_MODE = if ($Mode -eq 'Merge') { 'interrupt-merge' } else { 'interrupt' }
  $log = Join-Path $qa 'interrupt.stdout.txt'
  $err = Join-Path $qa 'interrupt.stderr.txt'
  $process = Start-Process -FilePath $flutter -ArgumentList @('test', '--no-pub', $worker) -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError $err
  try {
    $deadline = (Get-Date).AddSeconds(90)
    while (-not (Test-Path -LiteralPath $barrier) -and -not $process.HasExited -and (Get-Date) -lt $deadline) {
      Start-Sleep -Milliseconds 200
      $process.Refresh()
    }
    if (-not (Test-Path -LiteralPath $barrier)) {
      throw "Restore did not reach the transaction barrier. See $log and $err"
    }
    # Terminate only this launched worker and its descendants. The barrier is
    # inside SQLite's open restore transaction, before its commit.
    $all = @(Get-CimInstance Win32_Process)
    $frontier = @($process.Id)
    $descendants = @()
    while ($frontier.Count -gt 0) {
      $next = @($all | Where-Object { $frontier -contains $_.ParentProcessId })
      if ($next.Count -eq 0) { break }
      $descendants += $next
      $frontier = @($next | ForEach-Object { $_.ProcessId })
    }
    [array]::Reverse($descendants)
    foreach ($child in $descendants) {
      Stop-Process -Id $child.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
  } finally {
    $process.Refresh()
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
  }

  $env:STUDYSHIFT_RESTORE_PROCESS_MODE = 'verify'
  & $flutter test --no-pub $worker
  if ($LASTEXITCODE -ne 0) { throw 'Original records were not intact after process death.' }
  Write-Output "PASS: the interrupted $Mode transaction rolled back and all original synthetic records passed integrity checks."
} finally {
  Pop-Location
  Remove-Item Env:STUDYSHIFT_RESTORE_PROCESS_MODE -ErrorAction SilentlyContinue
  Remove-Item Env:STUDYSHIFT_RESTORE_CRASH_DATABASE -ErrorAction SilentlyContinue
  Remove-Item Env:STUDYSHIFT_RESTORE_CRASH_BARRIER -ErrorAction SilentlyContinue
}
