# Wisp version history

[Русский](../README.md) · [Documentation](README.md) · [Platform status](STATUS.md)

See the [release index](release-notes/) for 1.2.0 onward, including [Windows RC7](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.1-windows-rc7) and [Smart Engine 3.0](SMART-ENGINE.md).

## 1.1.0

[Split tunneling, Android app exclusions and macOS tunnel cleanup](release-notes/RELEASE_NOTES_v1.1.0.md)

## 1.0.8

[macOS DNS and YouTube fix, downloads and upgrade instructions](release-notes/RELEASE_NOTES_v1.0.8.md)

## 1.0.7

Live subscription synchronization, provider refresh intervals, clearer server selection, Mac search and expandable Android details. See [changes and acceptance tests](release-notes/RELEASE_NOTES_v1.0.7.md).

## 1.0.6

Apple Silicon Mac build 92 and Android build 5. Android gained a foreground VPN service, libbox integration, widgets and Quick Settings. Network-specific ranking and hourly checks keep track of available servers on both platforms. [Downloads and checksums](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6) · [Russian notes](../release-notes/RELEASE_NOTES_v1.0.6.md)

## 1.0.5

Mac failover after traffic verification failure and a tinted menu bar icon while connected. [Changes](https://github.com/DenisDudyrew/wisp/compare/v1.0.4...v1.0.5) · [Russian notes](../release-notes/RELEASE_NOTES_v1.0.5.md)

## 1.0.4

Full server names, addresses and ports, per-group sorting and a wider list when resizing. Forced VPN domain rules take precedence. Late process exits no longer invalidate a new session. Imports preserve port 80 and report skipped lines. [Russian notes](../release-notes/RELEASE_NOTES_v1.0.4.md)

## 1.0.3

Provider announcements prefixed with `base64:` are decoded on refresh. Invalid encoded content falls back to the original text. [Russian notes](../release-notes/RELEASE_NOTES_v1.0.3.md)

## 1.0.2

Faster recovery from silent traffic failure, optional switch notifications, collapsible provider cards, quota and expiry information, whole-subscription deletion and reimport. [Russian notes](../release-notes/RELEASE_NOTES_v1.0.2.md)

## 1.0.1

The power button now updates immediately and shows a progress indicator during connection and disconnection. [Russian notes](../release-notes/RELEASE_NOTES_v1.0.1.md)

## 1.0.0

Initial Apple Silicon release with sing-box TUN, a privileged launchd helper, profile and subscription import, automatic and manual selection, domain rules, traffic statistics and DNS checks for subscription downloads. [Russian notes](../release-notes/RELEASE_NOTES_v1.0.0.md)
