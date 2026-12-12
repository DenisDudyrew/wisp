# Wisp

[Русский](README.md) · **English** · [Documentation](docs/en/README.md)

Wisp is an open-source VPN client for macOS and Android. Bring a server link or an HTTPS subscription from your provider. Wisp checks that traffic can get through and looks for another working server if the current one fails.

**[Download for macOS](https://github.com/DenisDudyrew/wisp/releases/download/v1.0.6/Wisp-v1.0.6.pkg)** · **[Download for Android](https://github.com/DenisDudyrew/wisp/releases/download/v1.0.6/Wisp-Android-1.0.6-build5.apk)** · [Stable 1.0.6 and SHA-256 files](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6)

[Version 1.0.7](docs/en/RELEASE_NOTES_v1.0.7.md) is in testing. It keeps the running tunnel in sync with your server list and shows the next subscription refresh and the reason for a failed update.

| Platform | Requirements | Guide |
| --- | --- | --- |
| macOS | Apple Silicon, macOS 14 or later, administrator access | [Install or update](docs/en/INSTALL-macOS.md) |
| Android | Android 8 or later, arm64-v8a or x86_64 | [Install, configure and build](docs/en/Android.md) |
| Windows | Experimental x64 client for Windows 10 and 11 | [Build from source](windows/README.md) |

## Connect for the first time

1. Install Wisp and choose **Добавить точку или подписку** (Add a server or subscription).
2. Paste a share link or an HTTPS subscription URL. For a partially supported list, Wisp reports the skipped lines and the reason.
3. Choose **Авто** (Auto), press the power button and accept the system VPN prompt if shown. Wait for **Подключено** (Connected).
4. To use one specific server, select it and switch to **Вручную** (Manual). In 1.0.7 a checkmark shows the saved choice. The lime border marks the server carrying traffic.

[Auto, Speed and Stability](docs/en/ARCHITECTURE.md) share a local ranking for each network and check the active connection at different intervals. A successful check confirms access to the probe endpoints. Individual sites can still fail.

## Profiles and routing

Wisp reads individual links and plain or Base64-encoded URI lists. Supported protocols include VLESS with REALITY, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS4/4a/5, HTTP(S), AnyTLS, Naive HTTPS/QUIC and WireGuard. Clash YAML, internal `v2rayn://` links, WireGuard `.conf` files, XHTTP, mKCP and legacy QUIC transports for VLESS, VMess or Trojan are outside the current importer.

You can route domains directly or through the VPN. If rules overlap, **Always through VPN** takes priority. Direct destinations can see your network's public IP. Read the [DNS limitations](docs/en/ARCHITECTURE.md#routing-and-dns) and [security model](docs/en/SECURITY.md) before relying on these rules.

## Development

```sh
cargo test --manifest-path core/Cargo.toml --locked
git config --local core.hooksPath .githooks
```

Start a branch from current `main`. The pre-commit hook increments the patch version in [Version.xcconfig](Version.xcconfig) once per application branch. Documentation-only commits leave the version unchanged. Stage a deliberate version change yourself for minor or major releases. Resolve duplicate version numbers before merging concurrent branches. Android also needs an increasing `versionCode`.

| Directory | Contents |
| --- | --- |
| [core](core/) | Rust parsers, sing-box configuration generator and UniFFI bindings |
| [macos](macos/) | SwiftUI application, local storage and privileged helper |
| [android](android/) | Kotlin, Compose, VpnService and libbox |
| [windows](windows/) | WPF application and Rust CLI |
| [scripts](scripts/), [packaging](packaging/), [workflows](.github/workflows/) | Build scripts, installers and manually triggered CI |
| [app](app/) and [design-prototype](design-prototype/) | Interactive interface prototypes |

[Build for Mac](docs/en/STAGE0-macOS.md) · [Architecture and diagrams](docs/en/ARCHITECTURE.md) · [Platform status](docs/en/STATUS.md) · [Roadmap](docs/en/PLAN.md)

Wisp source is available under the [MIT License](LICENSE). See [third-party notices](docs/THIRD_PARTY_NOTICES.md) for sing-box and bundled licenses.
