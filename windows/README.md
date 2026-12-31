# Wisp for Windows 10 and 11 x64

[Русский](../docs/Windows.md) · [Project home](../README.en.md) · [Release notes](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.1)

**1.5.1 · stable release**

[Download the installer](https://github.com/DenisDudyrew/wisp/releases/download/v1.5.1/Wisp-1.5.1-Windows-x64-Setup.exe) · [Download SHA-256](https://github.com/DenisDudyrew/wisp/releases/download/v1.5.1/Wisp-1.5.1-Windows-x64-Setup.exe.sha256)

The installer includes the app, .NET 8, the Rust core and sing-box. Bring a server link or HTTPS subscription. Installation and TUN operation require administrator access.

<a id="verify"></a>
## Verify the download

The installer is unsigned. Save both files in the same folder and open PowerShell there.

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '.\Wisp-1.5.1-Windows-x64-Setup.exe'
Get-Content -LiteralPath '.\Wisp-1.5.1-Windows-x64-Setup.exe.sha256'
```

Compare the first command’s `Hash` with the long string before the filename in the second command’s output. Ignore case. If the values differ, do not run the installer. Check that the files belong to the same release. The checksum verifies file integrity but cannot authenticate the publisher.

## Install or update

1. Disconnect any other VPN. If Wisp is running, right-click the tray icon and choose **Выход из Wisp** (Quit). Closing the window only hides it.
2. Run the EXE and approve the Windows prompt. Install over your previous copy to update it.
3. Launch Wisp. Choose **Вставить из буфера** (Paste) or **Ввести ссылку вручную** (Enter manually). Skip this step if your profiles are already present.
4. Pick a mode, press the power button and wait for **Подключено** (Connected). Press it again to disconnect.

A new installation includes 14 days of automatic modes. After that, a personal code is required for those modes. Manual remains available indefinitely.

<a id="controls"></a>
## Controls

| Main window | Tray menu |
| --- | --- |
| ![Active exit and example measurements](../docs/images/windows-1.5.1.png) | ![Tray controls in Auto mode](../docs/images/windows-1.5.1-tray.png) |

Screenshots use a test profile and simulated traffic.

- **Server selection.** In Auto, Speed and Stability, clicking a row opens its actions. Switch to **Вручную** (Manual) before selecting a server. The tray offers **Сменить точку** (Change server) only in Manual.
- **Subscriptions.** Click the ellipsis below the two-line announcement to see the full message, data usage and expiry. If there is no announcement, look in the header.
- **Window.** The custom title bar has the logo and minimise, maximise and hide-to-tray buttons. Drag it to move the window, double-click to maximise and resize from the edges. Minimise and hide-to-tray keep the VPN connected; left-click the tray icon to restore the window.
- **Interface.** The embedded Onest font, a session traffic graph below the speed readout and smooth motion make the app calmer to use. Once connected, the power glyph turns into a checkmark and the active row gets a passing highlight. Point groups and Settings sections animate open and closed. When Windows animations are disabled, indicators stay static.
- **Settings.** Use the gear or `Ctrl+,`. Search with `Ctrl+F`. The built-in update check looks for stable releases; get prereleases from [GitHub Releases](https://github.com/DenisDudyrew/wisp/releases).

## Troubleshooting

Try the same server in Manual. For a single affected site, open **Настройки → Безопасность → Проверить маршрут сайта** to check its route. Enable the Smart Engine log, save and reproduce the issue. [Report the problem](https://github.com/DenisDudyrew/wisp/issues) with your Windows version, mode, time and network type. Keep subscription URLs, keys and activation codes private.

Version 1.5.1 checks cover the UI, installer and local engine behavior. TUN operation on live networks and recovery after sleep need further testing.

[Smart Engine recovery](../docs/en/SMART-ENGINE.md) · [Traffic routing](../docs/en/DIAGRAMS.md#routing)

## Build the public prototype

The following steps build the earlier portable prototype in this repository. For 1.5.1, use the installer above.

Requirements: Windows 10/11 x64, Rust stable, .NET 8 SDK, and an official sing-box Windows x64 executable.

```powershell
$env:SING_BOX_EXE = 'C:\tools\sing-box.exe'
.\windows\build.ps1
```

The full bundle is written to `windows/dist`. Run `Wisp.exe`; Windows will show UAC because sing-box needs administrator rights to install the system routes for a TUN inbound. Keep `sing-box.exe` and `wisp-windows-core.exe` beside Wisp.exe.
