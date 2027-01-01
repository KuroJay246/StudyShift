# Reproduce Galaxy display metrics in an ephemeral stock Android session.
# This does not emulate One UI, Samsung alarms or the Samsung launcher.
[CmdletBinding()]
param([switch]$Headless)
$ErrorActionPreference = 'Stop'
$serial = 'emulator-5582'
$root = Split-Path -Parent $PSScriptRoot
$previousHome = $env:ANDROID_USER_HOME
$previousAvd = $env:ANDROID_AVD_HOME
try {
    $env:ANDROID_USER_HOME = Join-Path $root '.devtools/android-user'
    $env:ANDROID_AVD_HOME = Join-Path $env:ANDROID_USER_HOME 'avd'
    if ('StudyShift' -notin @(emulator -list-avds)) { throw 'Existing StudyShift AVD required.' }
    if (adb devices | Select-String '^emulator-5582\s') { throw 'Emulator port already in use.' }
    if (Get-NetTCPConnection -LocalPort 5582,5583 -State Listen -ErrorAction SilentlyContinue) { throw 'Emulator port busy.' }
    $options = @('-avd','StudyShift','-port','5582','-read-only','-no-snapshot',
        '-gpu','host','-feature','-Vulkan','-no-audio','-no-boot-anim')
    if ($Headless) {
        $options += '-no-window'
    } elseif (Test-Path -LiteralPath (Join-Path $root '.devtools/skins/Galaxy_S23_FE/layout')) {
        $options += @('-skindir', ('"' + (Join-Path $root '.devtools/skins') + '"'), '-skin', 'Galaxy_S23_FE')
    }
    $process = Start-Process -FilePath (Get-Command emulator.exe).Source -ArgumentList $options -WindowStyle $(if ($Headless) { "Hidden" } else { "Normal" }) -PassThru
    $deadline = [DateTime]::UtcNow.AddMinutes(3)
    while ((adb -s $serial shell getprop sys.boot_completed 2>$null) -ne '1') {
        if ($process.HasExited -or [DateTime]::UtcNow -gt $deadline) { throw 'StudyShift emulator failed to boot.' }
        Start-Sleep -Seconds 2
    }
    if ((adb -s $serial emu avd name | Select-Object -First 1) -ne 'StudyShift') { throw 'Unexpected emulator.' }
    foreach ($command in @('wm size 1080x2340','wm density 450','settings put system font_scale 1.0',
        'settings put secure font_weight_adjustment 300','settings put global window_animation_scale 0.5',
        'settings put global transition_animation_scale 0.5','settings put global animator_duration_scale 0.5',
        'wm size','wm density')) {
        adb -s $serial shell $command
        if ($LASTEXITCODE) { throw "Failed on $serial - $command" }
    }
    Write-Output "Stock Android layout only. End session with adb -s $serial emu kill"
} finally {
    $env:ANDROID_USER_HOME = $previousHome
    $env:ANDROID_AVD_HOME = $previousAvd
}
