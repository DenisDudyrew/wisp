# Third-party notices

Wisp application and shared-core source code are licensed under the MIT License in [`LICENSE`](../LICENSE).

## sing-box

The macOS installer bundles the unmodified `sing-box` command-line program as a separate process. Wisp pins sing-box `v1.14.6`, upstream commit [`a713aee3058f97f3facc98e85244a3e73c82dca1`](https://github.com/SagerNet/sing-box/commit/a713aee3058f97f3facc98e85244a3e73c82dca1). sing-box is licensed under GNU GPL version 3 or (at your option) any later version; its upstream license text and the Go dependency license bundle are included in the installed app at `Wisp.app/Contents/Resources/Licenses/`.

Each Wisp GitHub release includes a source archive of the exact Wisp tag (including its build and packaging scripts), a vendored source archive of the locked Rust dependencies, and the complete corresponding sing-box source archive, built from that exact commit, alongside the installer. The sing-box archive contains the upstream `LICENSE`, `go.mod`, and `go.sum`. Each source archive has a SHA-256 file; the pinned upstream source is also available at the commit link above.

The app also includes a generated inventory of Rust crate licenses for the Apple Silicon target. CI generates it from the locked dependency graph, uses checksum-backed clarifications for crates with legacy license expressions, and fails if a dependency's license is unknown or outside the explicitly accepted set. Go license notices are checked against the exact sing-box build tags before they are packaged.
