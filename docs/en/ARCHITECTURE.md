# Wisp architecture

[Русский](../ARCHITECTURE.md) · [Documentation](README.md) · [Security boundaries](SECURITY.md)

For published builds, see [Smart Engine 3.0](SMART-ENGINE.md) and [application diagrams](DIAGRAMS.md). The implementation details below describe the earlier public source snapshot.

Wisp uses Rust to parse profiles and generate sing-box configuration. The native clients manage subscriptions, connection state and server ranking. sing-box handles network traffic.

## Components and trust boundaries

```mermaid
flowchart LR
    Feed["HTTPS subscription"] --> UI
    subgraph macOS
        UI["SwiftUI client"] <--> Store[("User profiles")]
        UI <-->|XPC| Helper["Privileged launchd helper"]
        Helper --> Box["sing-box CLI"]
    end
    subgraph Android
        Job["JobScheduler"] --> Profiles[("Encrypted profiles")]
        App["Compose client"] <--> Profiles
        Profiles --> Service["VpnService"]
        Service --> Lib["libbox"]
    end
    Feed --> Job
    UI --> Rust["Rust core"]
    Helper --> Rust
    Service --> Rust
    Box --> Node["Selected server"]
    Lib --> Node
    Node --> Site["Destination"]
    Box -->|Direct rule| Site
    Lib -->|Direct rule| Site
```

On macOS, `macos/Wisp` owns the UI, settings, monitoring and selection. `macos/Shared` contains storage, the subscription fetcher and XPC contracts. `macos/Helper` validates callers and parameters, builds configuration using the Rust core and manages sing-box. The helper service is `com.denisdudyrew.wisp.helper.v6`. The app bundle contains the helper and engine. System configuration and helper logs live under `/Library/Application Support/Wisp/`.

Android uses UniFFI from Kotlin. The foreground service controls libbox and the VPN interface. The experimental Windows client calls a Rust CLI from WPF and starts a separate sing-box process.

## Subscription lifecycle

The importer accepts share links, plain URI lists and Base64 lists. The core limits a URI to 64 KiB, input to 4 MiB and a subscription to 512 profiles. A partially valid response replaces the previous list with accepted profiles and reports skipped lines. A network error or a response without usable entries preserves the previous list.

In 1.0.7 the next refresh follows the last successful fetch plus the provider's `profile-update-interval` in hours. Missing or invalid intervals fall back to 12 hours. A failure records the reason and schedules a retry after 10 minutes. The running Mac app checks deadlines. Android uses a persisted network-constrained job. A stale response must not restore a deleted source.

```mermaid
flowchart TD
    Fetch["Refresh subscription"] --> Valid{"Usable profiles?"}
    Valid -->|No| Keep["Keep previous copy and record failure"]
    Valid -->|Yes| Save["Save profiles and metadata"]
    Save --> Changed{"Running VPN and changed URI set?"}
    Changed -->|No| Same["Keep session"]
    Changed -->|Yes| Choice{"Any servers left and manual choice valid if required?"}
    Choice -->|No| Stop["Stop VPN and request a new selection"]
    Choice -->|Yes| Reload["Rebuild tunnel and verify the preferred exit"]
```

The comparison uses unique raw URIs. Changing a subscription title, announcement or quota alone leaves the session running. Rebuilding the tunnel can briefly interrupt traffic. The Mac client suppresses rollback to a stale configuration after a profile change. A failed mode change can still restore the previous session.

## Connecting on macOS

```mermaid
sequenceDiagram
    actor User
    participant App as Wisp
    participant Helper as Root helper
    participant Tunnel as sing-box
    User->>App: Connect
    App->>Helper: Profiles, mode and domain rules over XPC
    Helper->>Helper: Validate input and generate JSON
    Helper->>Tunnel: Start TUN
    alt Startup fails
        Helper-->>App: Error
        App-->>User: Report failure
    else Process started
        Helper-->>App: Session and API token
        par Check exit
            App->>Tunnel: Probe selected server via Clash API
        and Check system traffic
            App->>App: Send HTTPS request
        end
        App-->>User: Show result and keep disconnect available
        User->>App: Disconnect
        App->>Helper: Stop session
        Helper->>Tunnel: SIGTERM
    end
```

The local API listens on `127.0.0.1:19090` with a per-session token. Wisp verifies both the selected exit and a system HTTPS request. The expected response is HTTP 204. A second operator provides a fallback probe. A delayed response from an old session cannot validate a new one.

## Smart Engine

For releases from 1.5.0 onward, see [selection and recovery](SMART-ENGINE.md). The ratings and intervals below apply to the earlier implementation.

Automatic modes use a selector for multiple servers. On Mac the local rating ranges from 1 to 5 and starts at 3. Ties favor the least recently checked server. History is scoped to the primary network service and gateway. Manual mode checks only the chosen server.

| Mode | Active check interval |
| --- | --- |
| Auto | 10 seconds |
| Speed | 8 seconds |
| Stability | 20 seconds |
| Manual | 20 seconds |

The engine checks candidates in order and stops at the first verified exit. It retries an unsuccessful check before continuing. Switching inside the selector retains the TUN interface and interrupts connections on the old exit. If the queue is exhausted, automatic search pauses for five seconds and tries again. Manual mode keeps checking the selected server.

On Mac, sustained success for at least 60 seconds and two checks can improve a rating once per session. A failure counts against a server when another server works on the same network during the pass. A network change or an inconclusive general outage preserves ratings. Hourly background checks update the ranking without switching the route.

On macOS and Android, Wisp checks the full server list every six hours during an active VPN session. Manual checks remain available at any time while connected.

The speed display reports current traffic. Interactive latency checks use HTTPS through a server during a session and TCP connection time for eligible servers while disconnected. UDP-only profiles have no offline TCP measurement. Opening the Mac window does not start a scan. Press the button again to cancel. Manual scans check at most two servers at once while connected. These interactive measurements do not affect ranking.

## Routing and DNS

TUN uses `auto_route` and `strict_route`. For recognized domains, forced VPN rules take precedence over direct rules, followed by the default exit. A direct destination sees the network's public IP.

In 1.1.0 the core uses the same policy for domain previews and sing-box. Existing custom lists remain active on upgrade. Empty lists send all traffic through the VPN. Changes apply at tunnel startup.

| Mode | Through the VPN | Direct |
| --- | --- | --- |
| `all` | All destinations | Only separately enabled LAN and app exclusions |
| `russia` | Other destinations and forced VPN domains | Russian domains and IP networks |
| `selected` | Selected domains and Wisp probes | Other public destinations |
| `custom` | Forced VPN domains and the default route | User-defined direct domains |

Android excludes whole apps before domain matching, including forced VPN rules. Inside the tunnel forced VPN rules win even over more specific direct domains. Wisp probes use the VPN. The LAN setting controls direct routing for private addresses, `.local` and `.home.arpa`.

Only in `russia` mode, the client refreshes the MetaCubeX [domains](https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geosite/category-ru.json) and [IP ranges](https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/sing/geo/geoip/ru.json) together at startup when the cache is over 24 hours old. Failure preserves the last validated pair. Without a cache, only `.ru`, `.su` and `.рф` are used.

On macOS the helper waits for the tunnel address on `utun9` and registers a temporary supplemental DNS service. System lookups for public domains default to `172.19.0.2`. sing-box forwards them to `8.8.8.8` over HTTPS through the selected exit. The engine uses direct DoH to `1.1.1.1` for bootstrap resolution, so hostname-based servers require access to this resolver.

The helper closes the temporary session when sing-box stops. Persistent network settings stay unchanged. More specific system rules and apps with independent DoH can take other paths. Direct domain rules use direct DNS through DoH on macOS or the underlying network on Android. IP rules can only decide after resolution. The preview sets `depends_on_ip` when an address may change the result. [Routing roadmap](PLAN.md#v110)

Run `scripts/check-macos-dns.sh connected` while connected and `scripts/check-macos-dns.sh disconnected` after disconnecting. These system DNS and HTTP checks run separately from Smart Engine. Verify the feed and video playback in a browser.
