# Local StudyShift Web Preview

This starts the existing Flutter app as a browser preview on a private IPv4 address. Use a current build of Flutter Web to open the printed URL or its QR code from Safari on the iPad. Both devices must be on the same trusted Wi-Fi network.

From PowerShell at the project root:

```powershell
.\tool\run-web-preview.ps1
```

If the computer has more than one active private network address, choose the Wi-Fi address explicitly:

```powershell
Get-NetIPConfiguration
.\tool\run-web-preview.ps1 -LanAddress 192.168.1.25
```

The runner binds Flutter's web server to that private address and port `8765`. It does not add firewall rules, forward ports, create a public tunnel, or upload the app. If Windows Firewall asks, allow access only on the Private network. Stop the preview with `Ctrl+C`.

The preview uses a separate browser database named `study_shift_local_preview`; it does not read or modify the Android app's private database. Use synthetic schedules in browser testing. Refreshing the browser reloads the latest code served by the local Flutter development process. The tool reports a URL and QR in the PowerShell terminal.

This is browser-based acceptance on iPad Safari. It does not build or verify a native iPad/iOS app. Native iOS acceptance still requires the Apple build/signing toolchain and must be tracked separately.
