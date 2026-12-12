# Build Wisp for macOS

[Русский](../STAGE0-macOS.md) · [Documentation](README.md)

Use an Apple Silicon Mac with Xcode, XcodeGen, Go and Rust. The deployment target is macOS 14. See the [manual workflow](../../.github/workflows/macos.yml) for tool versions.

## Prepare the toolchain

```sh
rustup target add aarch64-apple-darwin
cargo install uniffi --version 0.33.0 --locked --features cli
cargo install cargo-about --version 0.9.3 --locked --features cli
```

## Local test installer

Run from a clean checkout. Use an unused output directory. The test label controls artifact names. [Version.xcconfig](../../Version.xcconfig) supplies the application version.

```sh
build=$(git rev-list --count HEAD)
./scripts/build-macos-release.sh "v0.0.$build" "$build"
(cd "dist/v0.0.$build" && shasum -a 256 -c ./*.sha256)
```

The script runs Rust tests and sing-box configuration checks, generates Swift bindings, builds the application, removes extended attributes before signing, verifies the bundle and checks package ownership. It produces the PKG, Wisp source, pinned sing-box source, locked Rust dependency sources and SHA-256 files.

## Release preparation

For an approved release, create a matching local tag on the clean release commit and build from it.

```sh
tag="v$(awk '/^MARKETING_VERSION/ {print $3}' Version.xcconfig)"
git tag -a "$tag" -m "Wisp $tag"
./scripts/build-macos-release.sh
(cd "dist/$tag" && shasum -a 256 -c ./*.sha256)
```

After testing the installer and live tunnel, push the approved tag and prepare a draft release. Include the signed Android APK and its digest. Check asset names before publication. Update both README download sections once the release is available. GitHub Actions builds are started manually.

## Clean up test sessions

Disconnect the test tunnel normally and wait for its process to exit. Compare interfaces, routes and DNS settings before and after the test. Remove only registrations and temporary files created by the test. Keep profile links and tokens out of logs.
