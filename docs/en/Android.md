# Wisp for Android

[Русский](../../android/README.md) · [Documentation](README.md)

Package `com.denisdudyrew.wisp` supports Android 8.0 and later on arm64-v8a and x86_64. The foreground VPN service can keep running after you close the app screen.

## Install and update

Download the APK and matching SHA-256 file from [stable 1.0.6](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6). Verify the checksum, open the APK and approve installation. An in-place update must use the same signing certificate and a higher version code. The 1.0.7 build uses code 6.

Add a server or subscription and allow the VPN connection when Android prompts you. In 1.0.7 tap the mode button for the selection menu. Tap a protocol for the address, port, transport and measurement time. Tap the next refresh time for subscription details. Long announcements and warnings expand separately.

JobScheduler keeps the refresh job across restarts. The provider interval defaults to 12 hours. A failed refresh preserves the last usable copy and schedules a retry after 10 minutes. Network availability and battery restrictions can delay execution.

## Quick access and notifications

Open Wisp settings to add a compact or wide home screen widget or a Quick Settings tile. The wide widget includes the current server. The launcher widget picker and the Quick Settings editor also offer these controls.

Wisp creates its ongoing VPN notification and connection event notifications locally. Grant notification permission on Android 13 and later. Optional announcements require Firebase configuration for this package in `android/app/google-services.json` before building. Enabling **Пуши Wisp** subscribes to `wisp-announcements`. Data messages use the `title` and `body` fields.

## Build from source

Use JDK 17 or 21, Gradle 8.13, Android SDK 36, Build Tools 36.0.0, NDK 28.2.13676358, Go 1.26.11 and Rust. Run from the repository root with the installed command-line tools on PATH.

```sh
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
rustup target add aarch64-linux-android x86_64-linux-android
cargo install uniffi --version 0.33.0 --locked --features cli
go install github.com/sagernet/gomobile/cmd/gomobile@v0.1.12 github.com/sagernet/gomobile/cmd/gobind@v0.1.12
gradle --no-daemon -p android :app:lintRelease :app:assembleRelease
```

The unsigned output is `android/app/build/outputs/apk/release/app-release-unsigned.apk`. Run `zipalign -P 16 4` before signing with `apksigner sign`. Verify the signed APK with `apksigner verify --verbose --print-certs` and `zipalign -c -P 16 4`. Keep signing keys and passwords outside version control.

Android embeds libbox built from sing-box v1.14.6. See the [pinned source and flags](../../scripts/build-android-libbox.sh) and [license notices](../THIRD_PARTY_NOTICES.md).
