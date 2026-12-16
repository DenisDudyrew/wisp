#!/bin/bash
set -euo pipefail
umask 022

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export PATH="$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/bin:$PATH"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    echo "Usage: $0 [vX.Y.Z [build-number]] (v0.x.y for untagged test builds)"
    exit 0
fi
APP_VERSION="$(sed -nE 's/^MARKETING_VERSION = ([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' Version.xcconfig)"
if [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Invalid application version in Version.xcconfig." >&2
    exit 1
fi
TAG="${1:-v$APP_VERSION}"
if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ || "$#" -gt 2 ]]; then
    echo "Usage: $0 [vX.Y.Z [build-number]] (v0.x.y for untagged test builds)" >&2
    exit 2
fi

COMMIT="$(git rev-parse HEAD)"
if [[ "$TAG" != v0.* && "$TAG" != "v$APP_VERSION" ]]; then
    echo "Release tag $TAG does not match app version $APP_VERSION." >&2
    exit 1
fi
if [[ "$TAG" != v0.* ]] && [[ "$(git rev-parse --verify "refs/tags/$TAG^{commit}" 2>/dev/null || true)" != "$COMMIT" ]]; then
    echo "Check out the local release tag $TAG before building." >&2
    exit 1
fi
BUILD_NUMBER="${2:-$(git rev-list --count "$COMMIT")}"
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "Build number must be numeric." >&2
    exit 2
fi
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    echo "Commit or set aside tracked changes before building a release." >&2
    exit 1
fi
if [[ -n "$(git ls-files --others --exclude-standard -- core macos/Wisp macos/Helper macos/Shared packaging/macos scripts)" ]]; then
    echo "Commit or set aside untracked build inputs before building a release." >&2
    exit 1
fi
if [[ "$(uname -s)/$(uname -m)" != Darwin/arm64 ]]; then
    echo "Build this installer on an Apple Silicon Mac." >&2
    exit 1
fi
for tool in cargo uniffi-bindgen cargo-about go xcodegen xcodebuild; do
    if ! command -v "$tool" >/dev/null; then
        echo "Missing $tool. See docs/STAGE0-macOS.md for prerequisites." >&2
        exit 1
    fi
done

OUTPUT="$ROOT/dist/$TAG"
if [[ -e "$OUTPUT" || -L "$OUTPUT" ]]; then
    echo "Output already exists: $OUTPUT" >&2
    exit 1
fi
mkdir -p "$ROOT/dist"
WORK="$(mktemp -d "$ROOT/dist/.wisp-$TAG.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
ARTIFACTS="$WORK/artifacts"
mkdir "$ARTIFACTS"

cargo test --manifest-path core/Cargo.toml --locked
scripts/build-core.sh
scripts/build-singbox.sh
scripts/check-protocol-configs.sh

(
    cd macos
    xcodegen generate
    xcodebuild -project Wisp.xcodeproj -scheme Wisp -configuration Release \
      -destination 'platform=macOS,arch=arm64' -derivedDataPath "$WORK/build" \
      CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
      CODE_SIGNING_ALLOWED=NO build
)

APP="$WORK/build/Build/Products/Release/Wisp.app"
LAUNCH_SERVICES="$APP/Contents/Library/LaunchServices"
HELPER_ID=com.denisdudyrew.wisp.helper.v6
HELPER="$LAUNCH_SERVICES/com.denisdudyrew.wisp.helper"
LICENSES="$APP/Contents/Resources/Licenses"
mkdir -p "$LICENSES"
cp LICENSE "$LICENSES/wisp.txt"
cp docs/THIRD_PARTY_NOTICES.md "$LICENSES/"
cp vendor/sing-box/LICENSE "$LICENSES/sing-box.txt"
(
    cd core
    cargo about generate about.hbs > "$LICENSES/rust-third-party.md"
    cargo vendor --locked "$WORK/rust-vendor" >/dev/null
)
test -s "$LICENSES/rust-third-party.md"
tar -czf "$ARTIFACTS/wisp-rust-dependencies-source.tar.gz" -C "$WORK/rust-vendor" .

SINGBOX_TAG="${SINGBOX_VERSION:-$(git -C vendor/sing-box describe --tags --exact-match HEAD)}"
git -C vendor/sing-box archive --format=tar HEAD | gzip -n > "$ARTIFACTS/sing-box-$SINGBOX_TAG-source.tar.gz"
git archive --format=tar --prefix="wisp-$TAG/" "$COMMIT" | gzip -n > "$ARTIFACTS/wisp-$TAG-source.tar.gz"

test -x "$APP/Contents/MacOS/Wisp"
test -x "$HELPER"
test -x "$LAUNCH_SERVICES/sing-box"
xattr -cr "$APP"
codesign --force --sign - "$LAUNCH_SERVICES/sing-box"
codesign --force --sign - -i "$HELPER_ID" "$HELPER"
codesign --force --deep --sign - "$APP"
codesign -dv "$HELPER" > "$WORK/helper-signature" 2>&1
grep -Fx "Identifier=$HELPER_ID" "$WORK/helper-signature"

STAGE="$WORK/pkg-root"
mkdir -p "$STAGE/Applications" "$STAGE/Library/LaunchDaemons"
ditto --noextattr --norsrc "$APP" "$STAGE/Applications/Wisp.app"
cp macos/Helper/com.denisdudyrew.wisp.helper.plist "$STAGE/Library/LaunchDaemons/$HELPER_ID.plist"
xattr -cr "$STAGE"
if [[ -n "$(find "$STAGE" -name '._*' -print -quit)" ]]; then
    echo "Unexpected AppleDouble file in package staging." >&2
    exit 1
fi
codesign --verify --deep --strict --verbose=2 "$STAGE/Applications/Wisp.app"

PKG="$ARTIFACTS/Wisp-$TAG.pkg"
pkgbuild --root "$STAGE" \
  --scripts packaging/macos/scripts --component-plist packaging/macos/components.plist \
  --identifier com.denisdudyrew.wisp.pkg --version "$APP_VERSION" --install-location / \
  --ownership recommended "$PKG"
pkgutil --expand "$PKG" "$WORK/expanded-pkg"
lsbom -p f/ "$WORK/expanded-pkg/Bom" > "$WORK/pkg-owners"
awk -F '\t' -v plist="Library/LaunchDaemons/$HELPER_ID.plist" '
    { sub(/^\.\//, "", $1) }
    $1 ~ /^Applications\/Wisp\.app(\/|$)/ || $1 == plist {
        if ($2 != "0/0") { print "Unexpected package owner:", $0; invalid = 1 }
        if ($1 == "Applications/Wisp.app/Contents/MacOS/Wisp") app = 1
        if ($1 == plist) daemon = 1
    }
    END { exit !(app && daemon && !invalid) }
' "$WORK/pkg-owners"

(
    cd "$ARTIFACTS"
    for file in *.pkg *.tar.gz; do
        shasum -a 256 "$file" > "$file.sha256"
    done
)
mv "$ARTIFACTS" "$OUTPUT"
echo "Built release artifacts in $OUTPUT"
