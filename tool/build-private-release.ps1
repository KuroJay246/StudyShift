param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]] $GradleArgs
)

$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$SigningRoot = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'StudyShift\signing'
$Keystore = Join-Path $SigningRoot 'studyshift-release.jks'
$CredentialFile = Join-Path $SigningRoot 'release-password.xml'
$JdkRoot = Join-Path $ProjectRoot '.devtools\jdk-21.0.12.1+1'
$AndroidUserRoot = Join-Path $ProjectRoot '.devtools\android-user'
$FlutterRoot = Join-Path $ProjectRoot '.devtools\flutter'
$FlutterExe = Join-Path $FlutterRoot 'bin\flutter.bat'
$FlutterConfigRoot = Join-Path $ProjectRoot '.devtools\flutter-config'
$GeneratedPluginRegistrant = Join-Path $ProjectRoot 'app\android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java'
$OriginalGeneratedPluginRegistrant = $null

if (-not (Test-Path -LiteralPath $Keystore)) { throw 'The local StudyShift release keystore is missing.' }
if (-not (Test-Path -LiteralPath $CredentialFile)) { throw 'The Windows-user-protected signing password is missing.' }
if (-not (Test-Path -LiteralPath (Join-Path $JdkRoot 'bin\java.exe'))) { throw 'The project-local JDK 21 is missing.' }
if (-not (Test-Path -LiteralPath $FlutterExe)) { throw 'The project-local Flutter SDK is missing.' }

$Secret = Import-Clixml -LiteralPath $CredentialFile
$Password = [System.Net.NetworkCredential]::new('', $Secret).Password
$EnvironmentNames = @(
  'SHIFT_STUDY_KEYSTORE',
  'SHIFT_STUDY_KEYSTORE_PASSWORD',
  'SHIFT_STUDY_KEY_ALIAS',
  'SHIFT_STUDY_KEY_PASSWORD',
  'JAVA_HOME',
  'ANDROID_USER_HOME',
  'APPDATA'
)
$Previous = @{}
foreach ($Name in $EnvironmentNames) { $Previous[$Name] = [Environment]::GetEnvironmentVariable($Name, 'Process') }
$PreviousPath = $env:PATH
$BuildExitCode = 1

try {
  $env:SHIFT_STUDY_KEYSTORE = $Keystore
  $env:SHIFT_STUDY_KEYSTORE_PASSWORD = $Password
  $env:SHIFT_STUDY_KEY_ALIAS = 'studyshift-release'
  $env:SHIFT_STUDY_KEY_PASSWORD = $Password
  $env:JAVA_HOME = $JdkRoot
  $env:ANDROID_USER_HOME = $AndroidUserRoot
  $env:APPDATA = $FlutterConfigRoot
  $env:PATH = (Join-Path $JdkRoot 'bin') + ';' + $PreviousPath
  New-Item -ItemType Directory -Force -Path $FlutterConfigRoot | Out-Null
  & $FlutterExe config --jdk-dir $JdkRoot | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'Could not select the project-local JDK 21 for Flutter.' }

  $IsReleaseBuild = @($GradleArgs | Where-Object { $_ -eq '--release' -or $_ -match 'Release' }).Count -gt 0
  $PluginMetadata = Join-Path $ProjectRoot 'app\.flutter-plugins-dependencies'
  if ($IsReleaseBuild -and (Test-Path -LiteralPath $GeneratedPluginRegistrant) -and
      (Test-Path -LiteralPath $PluginMetadata)) {
    $PluginMetadataJson = Get-Content -LiteralPath $PluginMetadata -Raw | ConvertFrom-Json
    $DevAndroidPlugins = @($PluginMetadataJson.plugins.android | Where-Object { $_.dev_dependency -eq $true })
    if ($DevAndroidPlugins.Count -gt 0) {
      $OriginalGeneratedPluginRegistrant = [IO.File]::ReadAllBytes($GeneratedPluginRegistrant)
      $RegistrantText = [Text.Encoding]::UTF8.GetString($OriginalGeneratedPluginRegistrant)
      foreach ($Plugin in $DevAndroidPlugins) {
        $EscapedPluginName = [Regex]::Escape([string]$Plugin.name)
        $RegistrationPattern = "(?ms)^[ \t]*try \{\r?\n(?:(?!^[ \t]*\} catch \(Exception e\) \{).)*?^[ \t]*\} catch \(Exception e\) \{\r?\n[ \t]*Log\.e\(TAG, `"Error registering plugin $EscapedPluginName, [^`"]+`", e\);\r?\n[ \t]*\}\r?\n?"
        $RegistrationMatches = [Regex]::Matches($RegistrantText, $RegistrationPattern)
        if ($RegistrationMatches.Count -gt 1) {
          throw "Found multiple generated Android registrations for dev-only plugin '$($Plugin.name)'."
        }
        if ($RegistrationMatches.Count -eq 1) {
          $RegistrantText = [Regex]::Replace($RegistrantText, $RegistrationPattern, '')
        }
      }
      [IO.File]::WriteAllText($GeneratedPluginRegistrant, $RegistrantText, [Text.UTF8Encoding]::new($false))
    }
  }

  Push-Location (Join-Path $ProjectRoot 'app')
  try {
    & $FlutterExe @GradleArgs
    $BuildExitCode = $LASTEXITCODE
  }
  finally {
    Pop-Location
  }
}
finally {
  if ($null -ne $OriginalGeneratedPluginRegistrant) {
    [IO.File]::WriteAllBytes($GeneratedPluginRegistrant, $OriginalGeneratedPluginRegistrant)
  }
  foreach ($Name in $EnvironmentNames) {
    [Environment]::SetEnvironmentVariable($Name, $Previous[$Name], 'Process')
  }
  $env:PATH = $PreviousPath
  $Password = $null
  $Secret = $null
}

exit $BuildExitCode
