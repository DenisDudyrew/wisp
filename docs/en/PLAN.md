# Wisp roadmap

[Русский](../PLAN.md) · [Platform status](STATUS.md) · [Latest release](https://github.com/DenisDudyrew/wisp/releases/latest)

The goal is to import a subscription, turn the VPN on once and let Wisp recover as networks change. Users should always be able to tell where their traffic goes. The project owner completed daily-use acceptance of 1.0.6 on Mac and Android. Windows remains experimental.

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

- [ ] Show the app version and build number from the installed app metadata at the bottom of the Mac window and Android screen.
- [ ] Place “created by denisdudyrew” below the version in an elegant, legible handwritten typeface.

- [ ] Offer full VPN, direct routing for Russian resources, VPN only for chosen resources and custom rules.
- [ ] Add Android app exclusions and separate local network access. Explain that excluded apps bypass domain rules, including forced VPN rules.
- [ ] For overlapping domain rules, prioritize forced VPN and show which rule applies. Warn that direct access exposes the network's public IP.
- [ ] Make regional routing opt-in. Update domain and IP lists with rollback after failed updates.
- [ ] Move Android settings to a dedicated screen and add a native Mac settings window with ⌘,. Group connection, security, app and support options.
- [ ] Show the active routing mode, exception counts and LAN access. Explain conflicting rules before saving.
- [ ] Add favorites, pinned and recent servers, country, protocol and availability filters, long-press and context menus, manual connection and details.
- [ ] Add collapsible quota, expiry, refresh and availability information. Hide unknown values. Support renaming, expiry warnings and Android pull-to-refresh.

Acceptance requires predictable IPv4, IPv6 and DNS routing for each rule.

<a id="v120"></a>
## 1.2.0 · Smart Engine 2.0 and diagnostics

Today the automatic modes share a ranking. [Current check intervals](ARCHITECTURE.md#smart-engine) differ. Auto should balance latency and reliability, Speed should favor low latency and measured throughput, Stability should favor long sessions and fewer switches, and Manual should keep a single chosen server.

- [ ] Keep local per-network history and reduce the weight of older samples. Compare the proposed model with today's 1–5 rating.
- [ ] Start testing with 30% successful connections, 25% session stability, 20% latency, 15% selected service availability and 10% jitter. Redistribute missing weights. A network-wide outage should not penalize every server.
- [ ] Preserve the active route during background checks. A single 10 ms advantage should not interrupt a working session.
- [ ] Add on-demand internet, DNS and service tests for YouTube, Telegram, Instagram and ChatGPT. Report the failing stage and timing. Test YouTube home page and direct video playback separately.
- [ ] Preview sanitized diagnostics before copying. Include OS and Wisp versions, helper and tunnel state, probes, failures and switching reasons. Exclude server addresses, UUIDs, keys, tokens and subscription URLs.
- [ ] Add an Android mode sheet and Mac tooltips, a preferred Auto server separate from favorites, and stability details only when enough history exists.

A single site's failure must be distinguishable from a tunnel failure. Additional service probes default to off.

<a id="v130"></a>
## 1.3.0 · connection protection, network profiles and power

- [ ] Add an optional kill switch with clear behavior during outages, network changes, manual stops and direct exceptions.
- [ ] Associate local profiles with networks and make automatic switching opt-in.
- [ ] Measure Android power and traffic use on small and 300-server subscriptions. Adjust checks for battery saver, mobile data and screen-off operation.
- [ ] Add Mac menu bar status, exit, latency, throughput, controls, settings, feedback and quit. Offer optional menu bar speed.
- [ ] Show the active profile and distinguish blocked traffic from a normal disconnect.

Example profiles include home with LAN access, work with custom rules, public Wi-Fi with protection and mobile data with fewer background checks.

<a id="v140"></a>
## 1.4.0 · updates, migration and onboarding

- [ ] Compare the installed version with stable GitHub Releases. Show changes and let users choose when to download and install.
- [ ] Export and restore modes, rules and profiles with an overwrite preview. Exclude secrets by default.
- [ ] Add a welcome screen with explicit clipboard import, file import, Android QR scanning and subscription help.
- [ ] Offer system, light, dark and AMOLED themes. Keep Lime as the default accent and offer Ocean, Lavender, Sunset and Mono. Add a motion preference. The update prompt should show changes and offer Download and Later.

Acceptance requires migration without manually recreating rules.

<a id="v200"></a>
## 2.0.0 · Windows

- [ ] Build a Windows 10 and 11 x64 installer with update and rollback. Separate tunnel management from the UI.
- [ ] Bring subscription import, Smart Engine, routing, diagnostics and recovery to Windows.
- [ ] Clean up owned routes and DNS settings on stop and uninstall. Document platform differences.
- [ ] Align [design tokens](UX.md), quality indicators and states while preserving native controls, keyboard access, screen readers and large text.

Keep native clients, Rust, sing-box, one-click connection and local history. Cloud accounts, telemetry, AI features and engine replacement are outside this plan. GitHub Actions builds remain manual pending a separate quota review in January 2027.
