# Install Wisp on macOS

[Русский](../INSTALL-macOS.md) · [Documentation](README.md)

You need an Apple Silicon Mac running macOS 14 or later and administrator access.

## Install the stable version

1. Download [Wisp-v1.0.6.pkg](https://github.com/DenisDudyrew/wisp/releases/download/v1.0.6/Wisp-v1.0.6.pkg) and its [SHA-256 file](https://github.com/DenisDudyrew/wisp/releases/download/v1.0.6/Wisp-v1.0.6.pkg.sha256) into the same directory.
2. In that directory, run the following command and check for `OK`.

   ```sh
   shasum -a 256 -c Wisp-v1.0.6.pkg.sha256
   ```

3. Open the package and approve installation. If macOS blocks a verified package that you trust, see [Apple's instructions](https://support.apple.com/en-us/102445) for the per-item **Open Anyway** option under **System Settings → Privacy & Security**. Leave Gatekeeper enabled.
4. Launch Wisp from Applications, import your profile or subscription and connect. Wisp checks traffic before showing the connected state.

The package installs `/Applications/Wisp.app` and registers a service in `/Library/LaunchDaemons`. The helper and sing-box executables live inside the app. Copying an app bundle alone skips service registration.

## Upgrade

Disconnect the VPN and quit Wisp. Run the new installer over the current installation. The installer stops if it finds an active tunnel configuration. Profiles live separately in `~/Library/Application Support/Wisp/`.

For a local 1.0.7 build, use the checksum that came with that exact package. Confirm that your subscriptions and saved selection survived, then follow the [acceptance checklist](RELEASE_NOTES_v1.0.7.md).

## Trust

The app and helper use ad hoc signatures. The installer has no Developer ID signature or Apple notarization. A matching checksum confirms that the file matches the supplied digest. Publisher identity requires independent verification. See the [security model](SECURITY.md).
