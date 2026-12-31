# How Smart Engine 3.0 works

[Русский](../SMART-ENGINE.md) · [Documentation](README.md) · [Application diagrams](DIAGRAMS.md)

A **point** is a server profile. The **active exit** is the server carrying the current VPN session. You can have dozens of profiles and still use one exit at a time.

These diagrams describe the [published builds](STATUS.md). Check intervals and tunnel startup vary by platform.

## Server selection

```mermaid
flowchart TD
    Start["Imported servers and subscriptions"] --> Mode{"Mode"}
    Mode -->|Manual| Fixed["Only the selected server"]
    Mode -->|Automatic| Eligible["Filter compatible servers for this network"]
    Eligible --> Enough{"Any candidates?"}
    Enough -->|No| Help["Check subscriptions and modes"]
    Enough -->|Yes| Order["Order the candidates"]
    History["History for this network"] --> Order
    Pref["Preferred server in Auto"] --> Order
    Fixed --> Verify["Check the exit and traffic through the tunnel"]
    Order --> Verify
```

| Mode | What matters |
| --- | --- |
| Auto | Successful checks, latency and reliability on the current network. An eligible preferred server gets priority. |
| Speed | Sustained VPN throughput. History and latency help when measurements are scarce. |
| Stability | Long sessions and infrequent failures. |
| Manual | Only the chosen server. Wisp keeps retrying it if it fails. |

**Why skip the lowest ping?** A server that responds in 30 ms might drop connections frequently. Stability can favor one that responds in 60 ms and maintains long sessions. These numbers are illustrative.

Sorting, searching, favoriting and pinning change how you browse the list. Setting a preferred server in Auto affects the next selection. Wisp keeps a healthy session running when the preferred server comes back online.

In [Windows 1.5.1](../../windows/README.md), selecting a row in an automatic mode opens its actions. Switch to **Manual** first to change the server, including from the tray.

## Recovery

```mermaid
flowchart TD
    A["Traffic stops flowing"] --> Network{"Network available?"}
    Network -->|No| Pause["Wait for the network"] --> Network
    Network -->|Yes| Retry["Recheck the current exit"]
    Retry --> Works{"Does traffic pass?"}
    Works -->|Yes| OK["Connected"]
    Works -->|No| Auto{"Can Wisp change the server?"}
    Auto -->|No| Wait["Pause before retrying"] --> Network
    Auto -->|Yes| Probe["Probe a small group of backups"]
    Probe --> Found{"Any responses?"}
    Found -->|No| Wait
    Found -->|Yes| Change["Select a backup and verify traffic"] --> Works
```

- **Wi-Fi drops.** Wisp waits for connectivity and checks the route again. It keeps separate quality histories for different networks.
- **The network is up but the server fails.** When the mode allows switching and other eligible servers exist, Wisp probes backups. A successful probe is only the first step. Wisp verifies traffic after choosing the new exit.
- **One request fails.** A log entry for one failed connection can coexist with a working tunnel. Check the VPN status and the traffic verification result.

Changing the exit can change your public IP and interrupt open connections. Disconnecting ends the session and stops recovery.

## Speed mode

Ping measures latency in milliseconds. Upload and download counters show current traffic in Mbps. A fast server can show zero when idle. Comparing throughput takes repeated measurements under load.

```mermaid
flowchart TD
    Data{"Comparable measurements on this network?"}
    Data -->|No| Keep["Use availability, history and latency"]
    Data -->|Yes| Gain{"Consistent speed advantage?"}
    Gain -->|No| Stay["Keep the current exit"]
    Gain -->|Yes| Busy{"Active data transfer?"}
    Busy -->|Yes| Later["Defer the switch"]
    Busy -->|No| Check["Recheck the candidate and the speed gain"]
    Check --> Ready{"Still a good time to switch?"}
    Ready -->|No| Stay
    Ready -->|Yes| Switch["Switch and verify traffic"]
```

This diagram covers optimization of a working session. If the exit fails, Wisp follows the recovery flow above.

**One-time test.** In Speed mode, choose **Сравнить скорость** (Compare speed) and confirm data use. Wisp tests up to three exits through Cloudflare. The test budget is 15 MB, plus transport and VPN overhead. Wait for active transfers to finish first.

## Troubleshooting

1. Compare latency with actual download speed. Your local network and the download source can both limit throughput.
2. Choose Manual if a particular country matters. Automatic recovery can change the exit country.
3. If only some sites use the VPN, [check the routing rules](DIAGRAMS.md#routing). Switching servers will leave direct routing rules in place.
