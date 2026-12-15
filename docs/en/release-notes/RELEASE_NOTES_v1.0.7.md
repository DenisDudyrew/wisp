# Wisp 1.0.7 · subscriptions and active connections

[Русский](../../release-notes/RELEASE_NOTES_v1.0.7.md) · [Version history](../CHANGELOG.md) · [Stable 1.0.6](https://github.com/DenisDudyrew/wisp/releases/tag/v1.0.6)

These changes shipped in [1.0.8](RELEASE_NOTES_v1.0.8.md).

## Changes

- Wisp rebuilds the running tunnel when the set of server URIs changes. Traffic may pause briefly. Automatic modes first check the previous exit if it remains available, then look for a replacement. Losing a manual selection stops the VPN and prompts for a new choice.
- Removing the final source requires confirmation. A failed download or empty import retains the previous usable list. Updating only a subscription title keeps the session running.
- Subscription cards show the next refresh and the reason for the last failure. The default interval is 12 hours. Failed requests are scheduled for retry after 10 minutes.
- The active exit has a lime border. A checkmark identifies the saved choice. Tap a protocol for the address, port, transport and measurement time.
- Mac search opens with ⌘F. Android adds a mode menu, expandable provider details and a country flag when recognized. The active exit shows latency when available.

## Acceptance checklist

On each platform, use a test subscription with two working servers and a separate manually added fallback.

- [ ] Upgrade from 1.0.6 and check saved profiles and settings.
- [ ] Rename only the subscription in Auto and verify that the session timer keeps advancing.
- [ ] Change the list while retaining the exit. Then remove that exit upstream. Verify the replacement route and confirm that the removed server is absent from the next search.
- [ ] Remove a manually selected server and confirm that the VPN stops. Test both canceling and confirming removal of the final server.
- [ ] Close the window, wait for a scheduled refresh, return an error and then a valid response. Check the deadline, error and retained list.
- [ ] Disconnect and check routes and DNS. Omit subscription URLs, share links and tokens from reports.
