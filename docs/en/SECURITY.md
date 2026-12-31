# Security model

[Русский](../SECURITY.md) · [Documentation](README.md)

Profile links and subscription URLs can contain passwords, UUIDs and access tokens. The local API also uses a session secret. Treat provider input as untrusted and remove raw URIs, credentials and tokens from reports.

## Windows 1.5.1

The [Windows installer](../../windows/README.md#verify) is unsigned. The client runs with administrator privileges and starts sing-box as a separate process. Version 1.5.1 has no separate privileged service. Wisp protects stored profiles with Windows DPAPI for the signed-in user. Uninstalling the app leaves that user's profiles and settings in `%LOCALAPPDATA%\Wisp`.

Diagnostics are opt-in. The log groups individual connection errors by category and count. Review reports before sharing them and keep subscription links and activation codes private.

## macOS

| Boundary | Control | Remaining exposure |
| --- | --- | --- |
| Subscription provider | The fetcher checks all DNS answers, pins a public IP while preserving TLS hostname verification, bypasses HTTP proxies and rechecks same-origin HTTPS redirects. | System DNS, TLS and the system curl binary remain trusted. |
| App to privileged helper | XPC checks the installation path, active user ID, code identifier and protected root-owned bundle. | Ad hoc signatures provide no independent publisher identity. |
| Configuration | The helper limits input, generates JSON through Rust and validates its structure. | The parser, helper and sing-box are trusted components. |
| Local API | Loopback binding and a fresh token for each session. | Privileged local processes can access secrets. |
| Profile storage | JSON files use mode 0600 under a 0700 directory in the user's Application Support folder. System configuration and logs are restricted to root. | Other processes running as the same user may read the user files. |
| Installation | The PKG installs into protected paths and stops an upgrade if an active configuration exists. | No Developer ID signature or notarization. A digest from the same release checks download integrity. |

## Android

Profiles and subscription metadata are encrypted with AES-GCM using an Android Keystore key. UI preferences are separate. Android uses its platform HTTPS client. The DNS pinning policy above is specific to macOS.

JobScheduler stores the timing and network requirements. Subscription URLs stay in profile storage. Optional Firebase announcements require explicit configuration. In-place APK upgrades require the same signing certificate.

## Operational limits

The VPN provider handles traffic routed through its servers. Direct destinations can see the public IP of the user's network. Rebuilding the tunnel can interrupt protection. Removing the manual selection or the last server stops the VPN. Version 1.0.7 has no built-in kill switch.

A compromised operating system, root access, a compromised distribution account or compromised dependencies are outside the client threat model.

[Routing and DNS](ARCHITECTURE.md#routing-and-dns) · [Mac installation](INSTALL-macOS.md) · [Android](Android.md)
