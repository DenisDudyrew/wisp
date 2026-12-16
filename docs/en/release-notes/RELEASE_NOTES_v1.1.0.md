# Wisp 1.1.0 · Split tunneling

- [macOS 14+ · Apple Silicon · build 105](https://github.com/DenisDudyrew/wisp/releases/download/v1.1.0/Wisp-macOS-1.1.0-build105-arm64.pkg)
- [Android 8+ · arm64-v8a, x86_64 · build 10](https://github.com/DenisDudyrew/wisp/releases/download/v1.1.0/Wisp-Android-1.1.0-build10.apk)

Disconnect the VPN and quit Wisp before updating on Mac. The app is ad-hoc signed and has no Apple notarization.

Choose how to route traffic through Wisp. Send everything through the VPN, connect directly to Russian resources, tunnel only selected destinations or define custom rules. Check which rule applies to a domain in Settings.

- Android can exclude individual apps. Excluded apps bypass all Wisp domain rules.
- Both platforms have a separate local network setting, server filters and more compact subscription cards. Switch notifications are now in Settings.
- On macOS, closing the window keeps the VPN running. Quitting Wisp, losing the client process or moving the app to Trash stops its tunnel.

Direct connections expose your network’s public IP to the destination.
