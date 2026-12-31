# Third-party notices

Wisp application and shared-core source code are licensed under the MIT License in [`LICENSE`](../LICENSE).

## Windows 1.5.1

The [Windows release](https://github.com/DenisDudyrew/wisp/releases/tag/v1.5.1) includes Onest (Regular, Medium, SemiBold and Bold) by The Onest Project Authors. See the [Onest project](https://github.com/googlefonts/onest) and the SIL Open Font License 1.1 in `Licenses/Onest.txt` under the installation directory. The same directory contains notices for .NET, Windows Desktop, Rust dependencies and sing-box. The installer window embeds Onest Regular and Bold as well.

## sing-box

The macOS installer bundles the unmodified `sing-box` command-line program as a separate process. Wisp pins sing-box `v1.14.6`, upstream commit [`a713aee3058f97f3facc98e85244a3e73c82dca1`](https://github.com/SagerNet/sing-box/commit/a713aee3058f97f3facc98e85244a3e73c82dca1). sing-box is licensed under GNU GPL version 3 or (at your option) any later version; its upstream license text is included in the installed app at `Wisp.app/Contents/Resources/Licenses/`.

The macOS packaging script produces a source archive of the exact Wisp tag (including its build and packaging scripts), a vendored source archive of the locked Rust dependencies, and the complete corresponding sing-box source archive, built from that exact commit, alongside the installer. The sing-box archive contains the upstream `LICENSE`, `go.mod`, and `go.sum`. Each source archive has a SHA-256 file; the pinned upstream source is also available at the commit link above.

The macOS app also includes a generated inventory of Rust crate licenses for the Apple Silicon target. CI generates it from the locked dependency graph, uses checksum-backed clarifications for crates with legacy license expressions, and fails if a dependency's license is unknown or outside the explicitly accepted set. The source archive is generated from the pinned sing-box commit. The installer includes the upstream sing-box license and the generated Rust license inventory.

## Android

The Android build embeds libbox from the same pinned sing-box revision. See the [libbox build script](../scripts/build-android-libbox.sh) for build flags and the [Android guide](../android/README.md) for toolchain details. The APK includes the Wisp and sing-box license texts in `assets/licenses/`.

Android uses [ZXing Core 3.5.3](https://github.com/zxing/zxing/tree/zxing-3.5.3/core) for offline QR decoding. Copyright ZXing authors. Licensed under the Apache License 2.0, included in the APK at `assets/licenses/zxing.txt`.
