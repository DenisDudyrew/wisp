# Wisp 1.0.8 · DNS and connection checks on Mac

[Русский](../../release-notes/RELEASE_NOTES_v1.0.8.md) · [Release notes](README.md)

- On macOS, Wisp now identifies itself when fetching subscriptions. Some providers returned unusable VLESS credentials to browser clients. Refresh your subscription after installing the update.
- On macOS and Android, Wisp checks the full server list every six hours during an active VPN session. Manual checks remain available at any time while connected.
- Fixed YouTube reporting that the Mac was offline when the router could not resolve YouTube domains. Wisp routes system lookups through the tunnel while connected and preserves persistent DNS settings.
- Opening the window no longer starts a full scan every minute. Press the waveform button to start or stop a scan. While connected, manual scans check up to two servers at once.
- Wisp retries a failed check on a working server. When the local API times out, automatic mode rechecks the current exit first.
- Upgrading from 1.0.6 also includes [1.0.7 changes](RELEASE_NOTES_v1.0.7.md) for Mac and Android, including live subscription synchronization and the next refresh time.

Disconnect the VPN and quit Wisp before upgrading on Mac. [Mac installation](../INSTALL-macOS.md) · [Android](../Android.md)
