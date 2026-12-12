# Wisp for Windows

[Русский](../docs/Windows.md) · [Platform status](../docs/en/STATUS.md)

Experimental WPF client for Windows x64. It reuses the repository's Rust parser and sing-box config generator through the `wisp-windows-core.exe` helper. Imported profiles are encrypted for the current Windows user using DPAPI. The tunnel process uses the official sing-box Windows binary.

## Build

Requirements: Windows 10/11 x64, Rust stable, .NET 8 SDK, and an official sing-box Windows x64 executable.

```powershell
$env:SING_BOX_EXE = 'C:\tools\sing-box.exe'
.\windows\build.ps1
```

The full bundle is written to `windows/dist`. Run `Wisp.exe`; Windows will show UAC because sing-box needs administrator rights to install the system routes for a TUN inbound. Keep `sing-box.exe` and `wisp-windows-core.exe` beside Wisp.exe.

## Current scope

- Import a single share URI, plain/base64 subscription content, or an HTTPS subscription URL.
- Store nodes encrypted with Windows DPAPI for the signed-in user.
- Generate the existing Rust Smart Engine configuration in Auto, Speed, Stability, or Manual mode.
- Validate the config with `sing-box check`, then run and stop sing-box.

The first iteration is a test client, not an installer or Windows service. It requires elevation while the client runs; production packaging should move tunnel control into a narrow privileged service and add safer update/rollback handling. Live VPN behavior still needs to be verified on Windows hardware. Read sing-box output in the status area if a connection exits early.
