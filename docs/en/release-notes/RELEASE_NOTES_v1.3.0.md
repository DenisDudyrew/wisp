# Wisp 1.3.0 · Menu bar controls and smarter server selection

- [macOS 14+ · Apple Silicon · build 112](https://github.com/DenisDudyrew/wisp/releases/download/v1.3.0/Wisp-macOS-1.3.0-build112-arm64.pkg)
- [Android 8+ · arm64-v8a, x86_64 · build 15](https://github.com/DenisDudyrew/wisp/releases/download/v1.3.0/Wisp-Android-1.3.0-build15.apk)

Disconnect the VPN and quit Wisp before updating on Mac. The app is ad-hoc signed and has no Apple notarization.

## Smart Engine

Auto, Speed and Stability skip servers identified as Russian by flag or name. Servers marked LTE are eligible only on Android cellular networks. Manual mode keeps all servers available.

## macOS

- View connection and retry status, ping and transfer rates in the menu bar. Switch modes or choose a server from a scrollable list. Enable download speed in Settings.
- A slow server no longer holds up the next batch of checks. If the primary test endpoint stalls, Wisp starts a backup check after 400 ms.

## Android

- Wisp checks stable connections less often when the screen is off, the network is metered or Battery Saver is on. Scheduled full scans wait for better conditions. Network changes trigger a fresh check.
