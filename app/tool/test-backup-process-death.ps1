$ErrorActionPreference = 'Stop'

if (-not [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
  [System.Runtime.InteropServices.OSPlatform]::Windows
)) {
  throw 'This isolated process-tree test currently supports Windows only.'
}

$AppRoot = Split-Path -Parent $PSScriptRoot
$FlutterTool = Join-Path (Split-Path -Parent $AppRoot) '.devtools\flutter\bin\flutter.bat'
$WorkerTest = 'test/support/backup_restore_process_death_worker.dart'
$ModeVariable = 'STUDYSHIFT_RESTORE_PROCESS_MODE'
$DatabaseVariable = 'STUDYSHIFT_RESTORE_CRASH_DATABASE'
$BarrierVariable = 'STUDYSHIFT_RESTORE_CRASH_BARRIER'
$TempRoot = Join-Path ([System.IO.Path]::GetTempPath()) "studyshift-restore-death-$([guid]::NewGuid().ToString('N'))"
$DatabasePath = Join-Path $TempRoot 'schedule.sqlite'
$BarrierPath = Join-Path $TempRoot 'restore-paused.marker'
$WorkerProcess = $null
$WorkerStdoutTask = $null
$WorkerStderrTask = $null

if (-not (Test-Path -LiteralPath $FlutterTool)) {
  throw "The project-pinned Flutter tool was not found at $FlutterTool"
}

function Invoke-WorkerTest([string] $Mode) {
  $previousMode = [Environment]::GetEnvironmentVariable($ModeVariable, 'Process')
  $previousDatabase = [Environment]::GetEnvironmentVariable($DatabaseVariable, 'Process')
  $previousBarrier = [Environment]::GetEnvironmentVariable($BarrierVariable, 'Process')
  try {
    [Environment]::SetEnvironmentVariable($ModeVariable, $Mode, 'Process')
    [Environment]::SetEnvironmentVariable($DatabaseVariable, $DatabasePath, 'Process')
    [Environment]::SetEnvironmentVariable($BarrierVariable, $BarrierPath, 'Process')
    Push-Location -LiteralPath $AppRoot
    try {
      & $FlutterTool test --no-pub $WorkerTest
      if ($LASTEXITCODE -ne 0) {
        throw "Flutter worker mode '$Mode' failed with exit code $LASTEXITCODE."
      }
    }
    finally {
      Pop-Location
    }
  }
  finally {
    [Environment]::SetEnvironmentVariable($ModeVariable, $previousMode, 'Process')
    [Environment]::SetEnvironmentVariable($DatabaseVariable, $previousDatabase, 'Process')
    [Environment]::SetEnvironmentVariable($BarrierVariable, $previousBarrier, 'Process')
  }
}

function Stop-WorkerProcessTree {
  if ($null -eq $WorkerProcess -or $WorkerProcess.HasExited) { return }
  & taskkill.exe /PID $WorkerProcess.Id /T /F | Out-Null
  if ($LASTEXITCODE -ne 0 -and -not $WorkerProcess.HasExited) {
    throw "Could not terminate only the spawned Flutter worker tree (PID $($WorkerProcess.Id))."
  }
  if (-not $WorkerProcess.WaitForExit(15000)) {
    throw "The spawned Flutter worker root (PID $($WorkerProcess.Id)) did not exit after taskkill."
  }
}

try {
  [void][System.IO.Directory]::CreateDirectory($TempRoot)

  Write-Output 'Seeding original synthetic database state.'
  Invoke-WorkerTest 'seed'

  Write-Output 'Starting isolated child Flutter test for replace restore.'
  $command = '"{0}" test --no-pub {1}' -f $FlutterTool, $WorkerTest
  $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
  $startInfo.FileName = $env:ComSpec
  $startInfo.Arguments = '/d /s /c "' + $command + '"'
  $startInfo.WorkingDirectory = $AppRoot
  $startInfo.UseShellExecute = $false
  $startInfo.CreateNoWindow = $true
  $startInfo.RedirectStandardOutput = $true
  $startInfo.RedirectStandardError = $true
  $startInfo.EnvironmentVariables[$ModeVariable] = 'interrupt'
  $startInfo.EnvironmentVariables[$DatabaseVariable] = $DatabasePath
  $startInfo.EnvironmentVariables[$BarrierVariable] = $BarrierPath
  $WorkerProcess = [System.Diagnostics.Process]::Start($startInfo)
  $WorkerStdoutTask = $WorkerProcess.StandardOutput.ReadToEndAsync()
  $WorkerStderrTask = $WorkerProcess.StandardError.ReadToEndAsync()

  $deadline = [DateTime]::UtcNow.AddSeconds(90)
  while (-not (Test-Path -LiteralPath $BarrierPath) -and
         -not $WorkerProcess.HasExited -and
         [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 50
  }

  if (-not (Test-Path -LiteralPath $BarrierPath)) {
    if (-not $WorkerProcess.HasExited) { Stop-WorkerProcessTree }
    $out = $WorkerStdoutTask.GetAwaiter().GetResult()
    $err = $WorkerStderrTask.GetAwaiter().GetResult()
    throw "Restore worker never reached the in-transaction barrier. stdout=$out stderr=$err"
  }
  $barrier = [System.IO.File]::ReadAllText($BarrierPath)
  if ($barrier -ne 'replace-transaction-active' -or $WorkerProcess.HasExited) {
    throw 'The SQLite transaction barrier marker was invalid or the child had exited.'
  }

  Write-Output 'Terminating only the paused child Flutter test process tree.'
  Stop-WorkerProcessTree
  $childOut = $WorkerStdoutTask.GetAwaiter().GetResult()
  $childErr = $WorkerStderrTask.GetAwaiter().GetResult()
  if ($childOut -or $childErr) {
    Write-Output 'Interrupted worker output was captured; process termination was expected.'
  }

  Write-Output 'Reopening database and checking rollback and SQLite integrity.'
  Invoke-WorkerTest 'verify'
  Write-Output 'PASS: process-death replacement rollback preserved all original linked data.'
}
finally {
  if ($null -ne $WorkerProcess -and -not $WorkerProcess.HasExited) {
    Stop-WorkerProcessTree
  }
  if (Test-Path -LiteralPath $TempRoot) {
    [System.IO.Directory]::Delete($TempRoot, $true)
  }
}
