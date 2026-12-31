# Platform status

[Русский](../STATUS.md) · [Documentation](README.md)

| Platform | Release | Supported features |
| --- | --- | --- |
| macOS 14+, Apple Silicon | [1.5.0](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.0) · PKG 122 | System tunnel, menu bar controls, subscriptions, domain rules, Smart Engine |
| Android 8+, arm64-v8a and x86_64 | [1.5.0](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.0) · APK 25 | VPN service, subscriptions, automatic selection, domain rules, notifications, widgets and Quick Settings |
| [Windows 10/11 x64](../../windows/README.md) | [1.5.1 RC7](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.1-windows-rc7) · prerelease | EXE installer, tray controls, subscriptions, routing and Smart Engine |

## Current releases

[Smart Engine 3.0](SMART-ENGINE.md) checks VPN traffic, distinguishes loss of network from exit failure and compares throughput in Speed mode. Automatic modes include a 14-day trial. Manual remains available indefinitely. [Application diagrams](DIAGRAMS.md)

The public source snapshot predates these builds. [Release history](release-notes/) includes direct links to the binaries.

## Earlier milestones

The project owner completed daily-use acceptance of [1.0.6](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6) on macOS and Android. Both clients maintain a local ranking for each network. In 1.0.8, checks every six hours during a VPN session update that ranking while keeping the active route.

### [1.3.0](release-notes/RELEASE_NOTES_v1.3.0.md)

Switch modes and servers from the Mac menu bar. Android adjusts background checks to network and power conditions.

### [1.2.0](release-notes/RELEASE_NOTES_v1.2.0.md)

Auto balances latency and reliability. Speed favors low latency. Stability favors longer sessions and fewer failures. Manual keeps the selected server.

### [1.1.0](release-notes/RELEASE_NOTES_v1.1.0.md)

Choose how to route traffic through Wisp. Send everything through the VPN, connect directly to Russian resources, tunnel only selected destinations or define custom rules. Check which rule applies to a domain in Settings.

### [1.0.8](release-notes/RELEASE_NOTES_v1.0.8.md)

Fixed YouTube reporting that the Mac was offline while the VPN was connected.

### 1.0.7

Both clients synchronize changes to the server list with the running VPN. Refreshing only subscription metadata leaves the session running. Changes to the set of servers can briefly interrupt traffic.

Checks include 32 Rust tests, macOS import, fetch policy, helper lifecycle, VPN state and failover suites, plus an Android 17 emulator walkthrough of import, mode selection, server details and deletion. In-place upgrades and live provider tests remain on the [acceptance checklist](release-notes/RELEASE_NOTES_v1.0.7.md).

## Limits

Direct destinations can see the network's public IP. The macOS package lacks Developer ID signing and notarization. Windows RC7 is unsigned. Live TUN operation and recovery after sleep need further testing.

[Architecture](ARCHITECTURE.md) · [Security](SECURITY.md) · [Roadmap](PLAN.md)
