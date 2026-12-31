# Wisp development

[Documentation](README.md)

This guide covers the public source snapshot. For the published apps, see [Smart Engine 3.0](SMART-ENGINE.md), [application diagrams](DIAGRAMS.md) and [Windows 1.5.1](../../windows/README.md).

```sh
cargo test --manifest-path core/Cargo.toml --locked
git config --local core.hooksPath .githooks
```

Start a branch from current `main`. The pre-commit hook increments the patch version in [Version.xcconfig](../../Version.xcconfig) once per application branch. Documentation-only commits leave the version unchanged. Stage a deliberate version change yourself for minor or major releases. Resolve duplicate version numbers before merging concurrent branches. Android also needs an increasing `versionCode`.

| Directory | Contents |
| --- | --- |
| [core](../../core/) | Rust parsers, sing-box configuration generator and UniFFI bindings |
| [macos](../../macos/) | SwiftUI application, local storage and privileged helper |
| [android](../../android/) | Kotlin, Compose, VpnService and libbox |
| [windows](../../windows/) | WPF application and Rust CLI |
| [scripts](../../scripts/), [packaging](../../packaging/), [workflows](../../.github/workflows/) | Build scripts, installers and manually triggered CI |
| [app](../../app/) and [design-prototype](../../design-prototype/) | Interactive interface prototypes |

[Build for Mac](STAGE0-macOS.md) · [Architecture and diagrams](ARCHITECTURE.md) · [Platform status](STATUS.md) · [Roadmap](PLAN.md)

Wisp source is available under the [MIT License](../../LICENSE). See [third-party notices](../THIRD_PARTY_NOTICES.md) for sing-box and bundled licenses.

## Profiles and routing

Wisp reads individual links and plain or Base64-encoded URI lists. Supported protocols include VLESS with REALITY, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, SOCKS4/4a/5, HTTP(S), AnyTLS, Naive HTTPS/QUIC and WireGuard. The shared importer also reads standalone proxies from Clash/Mihomo YAML (`proxies`), sing-box JSON (`outbounds` and single-peer WireGuard `endpoints`) and Xray JSON objects or arrays, including Base64 wrappers. It skips routing, DNS, listeners, chains and external providers. For every HTTPS subscription Wisp requests four variants from the same URL (Wisp, Happ, Clash.Meta and sing-box), merges compatible endpoints by connection settings and keeps the first name for duplicates.

Internal `v2rayn://` links, WireGuard `.conf` files, XHTTP, mKCP and legacy QUIC transports for VLESS, VMess or Trojan are outside the current importer.

You can route domains directly or through the VPN. If rules overlap, **Always through VPN** takes priority. Direct destinations can see your network's public IP. Read the [DNS limitations](ARCHITECTURE.md#routing-and-dns) and [security model](SECURITY.md) before relying on these rules.
