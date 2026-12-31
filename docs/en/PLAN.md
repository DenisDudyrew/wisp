# Wisp roadmap

[Русский](../PLAN.md) · [Platform status](STATUS.md) · [Latest release](https://github.com/DenisDudyrew/wisp/releases/latest)

The goal is to import a subscription, turn the VPN on once and let Wisp recover as networks change. Users should always be able to tell where their traffic goes. The project owner completed daily-use acceptance of 1.0.6 on Mac and Android. [Windows 1.5.1](../../windows/README.md) is available as a stable release.

Use the [Android reference](../mockups/android.png) to design new flows, then adapt controls to each platform. Keep the 1.0.6 Mac window layout, default size and resizing behavior. The [menu bar concept](../mockups/menu.png) is a future direction. Dates for future releases are open.

<a id="v107"></a>
## 1.0.7 · subscriptions and the active tunnel

The Mac client could previously remove a subscription from the list while sing-box continued using the old configuration. The active exit could lose its visible name.

- [x] Apply server changes to the running tunnel. Retain the current automatic exit when possible, find a replacement otherwise and ask for a new selection when a manual server disappears.
- [x] Warn before removing the final source. Retain the previous usable copy on failure.
- [x] Respect provider intervals on both platforms. Schedule outside the screen and display the next refresh and last error.
- [x] Update 1.0.6 downloads and platform documentation, synchronize the release baseline and remove Finder metadata before signing.
- [x] Add an Android mode menu, expandable announcements and details, visible warnings, a centered power button, compact scrolling controls and exit information.
- [x] Show progress, steady connected glow and amber recovery with text and reduced motion support.
- [x] Distinguish the saved selection from the active exit. Show server details and distinguish missing measurements from failed checks.
- [x] Add Mac search with ⌘F and restore collapsed groups when the query clears.

[Live acceptance tests](release-notes/RELEASE_NOTES_v1.0.7.md) remain pending. A removed server must never return during failover. Renaming a subscription must keep the session running.

<a id="v108"></a>
## 1.0.8 · system DNS and YouTube access on macOS

In 1.0.7 the Wisp connectivity probe returned HTTP 204 while system DNS queries reached the router outside the tunnel. YouTube lookups returned `NXDOMAIN` and `SERVFAIL`. Using addresses obtained over DNS over HTTPS, the home page returned HTTP 200 through the same VPN. The `hijack-dns` rule only handles queries that enter the TUN interface.

- [x] Route system lookups for public domains through DNS over HTTPS (DoH) inside the VPN.
- [ ] On a Mac, test network and exit changes and verify that the original DNS works after disconnect and a crash.
- [x] Restore automatic or manually configured DNS settings after disconnect, startup failure or a crash. Preserve the settings of any newly connected network.
- [x] Verify YouTube access separately from the HTTP 204 probe. The project owner confirmed the fix on Mac.

Acceptance requires YouTube to work on the affected network without manual IP or DNS overrides. After the VPN stops, the original resolver must work again.

<a id="v110"></a>
## 1.1.0 · split tunneling

### Implemented in test builds

macOS 1.1.0 (102) and Android 1.1.0 (8). Routing worked during manual testing. Keep the current server list. Settings and subscription cards felt crowded.

- [x] Offer full VPN, direct routing for Russian resources, VPN only for chosen resources and custom rules.
- [x] Add Android app exclusions and separate local network access. Explain that excluded apps bypass domain rules, including forced VPN rules.
- [x] For overlapping domain rules, prioritize forced VPN and show which rule applies. Warn that direct access exposes the network's public IP.
- [x] Make regional routing opt-in. Update domain and IP lists with rollback after failed updates.

Local sing-box tests passed 104 routing checks and 112 DNS checks (A and AAAA) across four modes and both platform configurations. The tests used simulated exits and resolvers. System TUN behavior and Android app exclusions still need device testing.

### UI/UX · Settings, servers and subscriptions

- [x] Show the app version and build number from the installed app metadata at the bottom of the Mac window and Android screen.
- [x] Place “created by denisdudyrew” below the version in an elegant, legible handwritten typeface.
- [x] Use the W from the Wisp app icon for the Android Quick Settings tile.
- [x] Move Android settings to a dedicated screen and add a native Mac settings window with ⌘,. Group connection, security, app and support options.
- [x] Show the active routing mode, exception counts and LAN access. Explain conflicting rules before saving.
- [x] Add favorites, pinned and recent servers, country, protocol and availability filters, long-press and context menus, manual connection and details.
- [x] Add collapsible quota, expiry, refresh and availability information. Hide unknown values. Support renaming, expiry warnings and Android pull-to-refresh.

### Follow-up work

Implemented in macOS test build 103 and Android test build 9. Retest filter highlighting during live traffic updates, the `⌘,` shortcut and card height on small Android screens.

- [x] **Settings access.** Add a gear button to the main screen on both platforms. On Mac, open settings in the main window with a clear way back to the server list. Keep `⌘,` as a shortcut to the same screen.
- [x] **Settings appearance.** Match the typography, colors, spacing and controls of the main Wisp screen. Keep common actions visible and reveal additional options on demand. Retain the current sections.
- [x] **Routing.** Simplify mode selection. Explain which destinations use the VPN and which connect directly next to each option. Keep the selected mode’s description visible. For VPN only on selected sites, explicitly state that all other public sites connect directly. Add brief guidance for domain lists, app exclusions and LAN access.
- [x] **Version and signature.** Use smaller type and less padding on both platforms. Show `v 1.1.0` and “created by denisdudyrew” on one line, keeping the handwritten signature. Read the version from app metadata and hide the build number.
- [x] **Mac filters.** Fix flickering and lost hover highlights. Verify that highlighting follows the pointer across items and submenus while the selected filter stays applied.
- [x] **Subscription cards.** Reduce card height and vertical spacing. Keep the name, a short status and important warnings visible when collapsed. Expand to show usage, expiration and refresh details. Check how many servers fit in a narrow Mac window and on a small Android screen.

### After the second test round

- [x] Preview up to two lines of subscription text on Mac and Android. Use an ellipsis to expand the message and details, and an up chevron to collapse them. Place the ellipsis in the header when there is no message.
- [x] Remove subscription renaming and preserve previously saved names.
- [x] Match Android settings to the Mac layout and styling. Keep Android app exclusions, notifications, widgets and Quick Settings tile controls.
- [x] Keep the server switch notification toggle only in Settings → App on both Mac and Android.

Acceptance requires predictable IPv4, IPv6 and DNS routing for each rule.

<a id="v120"></a>
## 1.2.0 · Smart Engine 2.0

The engine uses up to 64 checks per server and network from the last seven days. Older results lose weight exponentially over a two-day time scale. Missing metrics are skipped. The previous rating breaks ties.

| Mode | Success | Session duration | Latency | Jitter |
| --- | ---: | ---: | ---: | ---: |
| Auto | 30 | 25 | 20 | 10 |
| Speed | 20 | 5 | 65 | 10 |
| Stability | 40 | 40 | 5 | 15 |

- [x] Preserve a working route. Manual uses only the selected server. A confirmed failure lowers priority for five minutes, even for the preferred Auto server. An outage affecting every server leaves scores intact.
- [x] Add an Android mode sheet, Mac hints, a preferred Auto server independent of favorites, the selection reason and the success rate after five checks.
- [x] Retain the last ping across checks, show the last five switches and allow resetting statistics. Skip scheduled full scans on metered Android networks.
- [x] Move subscription warnings out of provider cards and show import and update feedback in pop-ups.
- [ ] Compare recovery time, connection time and unwanted switches against 1.1.0 on real networks. Check error messages and skipped line numbers on both platforms.

<a id="v130"></a>
## 1.3.0 · Performance and everyday controls

- [x] Exclude Russian exits from automatic selection on Mac and Android. Share Smart Engine status with the Mac menu and scroll the server list after seven visible rows.
- [x] Exclude LTE-labelled servers in Auto, Speed and Stability on Mac and on non-cellular Android networks. Keep all servers available for manual selection.
- [x] On macOS, start the next manual probe as soon as a slot opens.
- [x] On Android, adapt checks to connection stability, screen state, metered networks and power saving. Defer scheduled scans under these constraints and keep manual scans available.
- [x] Add mode and server selection, ping, transfer rates, settings and quit to the Mac menu. Make menu bar download speed optional. Preserve the main window layout.
- [x] On Mac, start the backup check after 400 ms if the primary stalls. Verify menu rendering and compare simulated checks, CPU time and memory with 1.2.0.
- [ ] Measure end-to-end connection and scan times on real subscriptions, including 300 servers.
- [ ] Measure Android battery use and traffic over 24 hours under comparable conditions.
- [ ] Verify menu actions, Mac wake, Wi-Fi → LTE → Wi-Fi, unstable links and long sessions. Compare recovery times and unintended switches with 1.2.0 and fix regressions before release.

<a id="v135"></a>
## 1.3.5 · Universal subscription import

- [x] Update the in-app version number to 1.3.5.
- [x] Add a 1×1 VPN toggle, a 3×1 server and latency widget and a 2×2 VPN speed widget on Android.
- [x] Publish Wisp for macOS and Android with the tag `v1.3.5`. Include provider-independent subscription import and fixes for the macOS background service.

<a id="v140"></a>
## 1.4.0 · Updates and first launch

Keep Wisp’s visual identity consistent across macOS and Android with the signature Lime color `#D4F58A`.

### Updates

- [x] Check the latest stable GitHub release automatically and on demand. Show the version, build number, GitHub link and update check in About.
- [x] Show the new version, brief release notes and Download and Later buttons. Select the right build for the device. Users initiate both download and installation.
- [x] Show What’s New once after each update.

### First launch

- [x] When the server list is empty, show one welcome screen with Paste from Clipboard as the primary action, manual link entry and a “What is a subscription?” guide. Read the clipboard only on request.
- [x] On Android, scan QR codes with the camera or from gallery images.
- [x] Explain import errors and suggest a next step. Respect the system’s reduced motion setting.

### Stability checks carried over from 1.3.0

- [ ] Test recovery after Mac sleep, Wi-Fi → LTE → Wi-Fi transitions and long sessions on unstable networks.
- [ ] Measure Android battery and data usage over 24 hours. Time connections and scans with real subscriptions containing at least 300 servers.

**Ready when** new users on both platforms can import a subscription and connect without help, existing users can find and download the correct update, stability results are recorded and regressions are fixed.

<a id="v200"></a>
## 2.0.0 · Windows

- [x] Publish a stable Windows 10 and 11 x64 installer.
- [ ] Verify updates and rollback. Separate tunnel management from the UI.
- [x] Bring subscription import, Smart Engine, routing and diagnostics to Windows.
- [ ] Verify recovery after sleep and network changes on live VPN connections.
- [ ] Clean up owned routes and DNS settings on stop and uninstall. Document platform differences.
- [ ] Align [design tokens](UX.md), quality indicators and states while preserving native controls, keyboard access, screen readers and large text.

## Backlog · no scheduled release

- [ ] Network profiles for home, work, mobile data and public Wi-Fi. Allow opt-in automatic switching and show the active profile.

## What stays in place

Keep native clients, Rust, sing-box, one-click connection and local history. Cloud accounts, telemetry, AI features and engine replacement are outside this plan. GitHub Actions builds remain manual pending a separate quota review in January 2027.

## After 2.0.0 · Smart Engine monetization

Before the TikTok video, test a 14-day trial followed by an optional one-time purchase. The target price is RUB 299.

- [ ] Give everyone full access for 14 days. Explain upfront what stays free. No automatic charge.
- [ ] **Wisp Free** keeps manual server selection, subscriptions, ping checks, split tunneling and saved settings. No ads, mandatory registration or speed limits imposed by Wisp.
- [ ] **Wisp Pro** unlocks Smart Engine permanently, including Auto, Speed, Stability and automatic failover. Server access is separate.
- [ ] Plan purchase restoration, use on multiple personal devices and offline license validation.

- [ ] Assess moving future versions away from MIT and making the repository private. Check contributor rights, existing releases and GPL obligations for sing-box and Android libbox before deciding. Choose a public download link for the video.

## After 2.0.0 · TikTok video

- [ ] Create a 20–25 second vertical video with motion graphics, voiceover and captions. Show how Smart Engine 2.0 selects a server and Wisp connects to it on macOS and Android.
- [ ] Show the public Wisp download URL in the closing shot and include a link when publishing.
