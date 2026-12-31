# Wisp

[Русский](README.md) · **English**

A VPN client for **Windows, macOS and Android**. Add your provider’s subscription or a server link. Wisp checks that traffic goes through the VPN and can try a backup server if the connection fails in an automatic mode.

**Bring your own server or subscription.** Wisp does not supply servers.

## Download and install

| Device | Download | Installation |
| --- | --- | --- |
| Windows 10 and 11 · x64 | [EXE · 1.5.1 RC7](https://github.com/DenisDudyrew/wisp/releases/download/v1.5.1-windows-rc7/Wisp-1.5.1-Windows-x64-Setup.exe) · prerelease | [Install or update](windows/README.md) |
| macOS 14+ · Apple silicon | [PKG · 1.5.0](https://github.com/DenisDudyrew/wisp/releases/download/v1.5.0/Wisp-macOS-1.5.0-build122-arm64.pkg) · stable | [Mac guide](docs/en/INSTALL-macOS.md) |
| Android 8+ · ARM64 and x86_64 | [APK · 1.5.0](https://github.com/DenisDudyrew/wisp/releases/download/v1.5.0/Wisp-Android-1.5.0-build25.apk) · stable | [Android guide](docs/en/Android.md) |

**Windows** — the installer is unsigned. [Check its SHA-256](windows/README.md#verify) before running it. Installation and VPN operation require administrator access.

[Windows RC7 release](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.1-windows-rc7) · [Stable Mac and Android release](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.0) · [All releases](https://github.com/DenisDudyrew/wisp/releases)

## Connect for the first time

1. Copy your server link or subscription URL from your provider.
2. Select **Вставить из буфера** (Paste from clipboard) on the welcome screen or enter the link manually. On Android you can also photograph a QR code or choose an image from your gallery.
3. If the import dialog opens, review the link and select **Добавить** (Add). Servers will appear in the list of points.
4. Choose **Авто** (Auto), or switch to **Вручную** (Manual) and select a server. Press the power button and approve the VPN prompt if asked.
5. Wait for **Подключено** (Connected). Press the power button again to disconnect.

A new installation includes **14 days** of automatic modes. After that, these modes require a personal code. **Manual** remains available indefinitely. Your provider determines when your server subscription expires.

## Choose a mode

| Mode | When to use it |
| --- | --- |
| **Авто** (Auto) | Everyday use. Wisp remembers how servers performed on your current network. |
| **Скорость** (Speed) | File transfers. Wisp compares sustained VPN throughput in Mbps. |
| **Стабильность** (Stability) | Long sessions where you want to avoid interruptions. |
| **Вручную** (Manual) | When you need a specific country or server. Switch to Manual first, then select a server. |

### How Smart Engine picks a server

Ping measures response time. For a large download, the amount of data delivered per second matters more. In Speed mode, you can compare servers using Cloudflare. Wisp asks before using data for this test.

[Server selection and recovery](docs/en/SMART-ENGINE.md) · [Import, connection and routing diagrams](docs/en/DIAGRAMS.md)

## More ways to use Wisp

- **Set rules for websites.** Open your bank’s website directly and always use the VPN for your work portal. Sites you access directly can see your usual public IP address.
- **Compare servers.** Sort the list by latency. A lower number in milliseconds means a quicker response.
- **On Windows**, right-click the tray icon for modes and settings. Closing the window keeps the VPN running. Choose **Выход из Wisp** to quit.
- **On Mac**, control the VPN from the menu bar. Closing the window keeps you connected. Quitting Wisp disconnects the VPN.
- **On Android**, add a home screen widget or a Wisp tile in Quick Settings.

### Why are some servers missing?

Wisp reads link lists, Clash/Mihomo YAML, sing-box JSON and Xray JSON. It imports compatible endpoints and keeps its own DNS and routing settings. [Supported formats and limitations](docs/en/DEVELOPMENT.md#profiles-and-routing)

## Documentation and source

This repository contains source code for an earlier version of Wisp. Use the downloads above for the current builds. See [platform status](docs/en/STATUS.md) for the differences.

[Release notes](docs/en/release-notes/) · [Documentation](docs/en/README.md) · [Report an issue](https://github.com/DenisDudyrew/wisp/issues) · [Source code license (MIT)](LICENSE)
