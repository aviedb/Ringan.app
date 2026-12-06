#!/bin/bash
# Builds a release of Ringan: a universal (Apple silicon + Intel) Release build, signed with the
# self-signed release certificate (see scripts/make-signing-certificate.sh), zipped for download.
# The GitHub Actions release pipeline runs this same script.
#
# Usage: scripts/build-release.sh <version> [build number]
#   scripts/build-release.sh 1.0.0         -> dist/Ringan-1.0.0.zip, build number from Config/Version.xcconfig
#   scripts/build-release.sh 1.1.0 42      -> build number 42 (CI passes its run number)
#
# Environment (optional):
#   SIGNING_IDENTITY  certificate name to sign with (default "Ringan Release Signing")
#   SIGNING_KEYCHAIN  keychain that holds it (default: your normal keychains; CI uses a temporary one)

set -euo pipefail

VERSION="${1:?Usage: scripts/build-release.sh <version> [build number]}"
BUILD_NUMBER="${2:-}"
IDENTITY="${SIGNING_IDENTITY:-Ringan Release Signing}"

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
    echo "The version must look like 1.2.0 or 1.2.0-beta.1 (got \"$VERSION\")."
    exit 1
fi
# Bundle versions can't carry "-beta.1", so the app itself shows 1.2.0; the tag and zip keep the full name.
BUNDLE_VERSION="${VERSION%%-*}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="$ROOT/build/release"
DIST="$ROOT/dist"
APP="$DERIVED/Build/Products/Release/Ringan.app"
ZIP="$DIST/Ringan-$VERSION.zip"

KEYCHAIN_ARGS=()
if [ -n "${SIGNING_KEYCHAIN:-}" ]; then KEYCHAIN_ARGS=(--keychain "$SIGNING_KEYCHAIN"); fi

echo "==> Building Ringan $VERSION"
BUILD_SETTINGS=(MARKETING_VERSION="$BUNDLE_VERSION" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO
                CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=)
if [ -n "$BUILD_NUMBER" ]; then BUILD_SETTINGS+=(CURRENT_PROJECT_VERSION="$BUILD_NUMBER"); fi
rm -rf "$DERIVED"
xcodebuild -project "$ROOT/Ringan.xcodeproj" -scheme Ringan -configuration Release \
    -destination "generic/platform=macOS" -derivedDataPath "$DERIVED" "${BUILD_SETTINGS[@]}" build -quiet

echo "==> Signing with \"$IDENTITY\""
# Inside out: anything nested first, then the app itself. Sparkle.framework carries helpers of its own
# (Autoupdate, Updater.app, Installer.xpc and Downloader.xpc), and each needs the same signature.
# --preserve-metadata keeps their entitlements (Downloader.xpc needs network access).
# No secure timestamp: Apple's timestamp server only serves Apple-issued certificates.
while IFS= read -r -d '' nested; do
    codesign --force --sign "$IDENTITY" ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --timestamp=none \
        --preserve-metadata=entitlements "$nested"
done < <(find "$APP/Contents" -depth ! -type l \( -name "*.framework" -o -name "*.xpc" -o -name "*.app" -o -name "*.dylib" \
                                                -o \( -name "Autoupdate" -type f \) \) -print0)
codesign --force --sign "$IDENTITY" ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --timestamp=none "$APP"

echo "==> Checking the signature"
codesign --verify --deep --strict "$APP"
codesign -d --requirements - "$APP" 2>/dev/null | sed -n 's/^designated => /    designated requirement: /p'
lipo -archs "$APP/Contents/MacOS/Ringan" | sed 's/^/    architectures: /'
echo "    version: $(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" \
     "(build $(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist"))"

echo "==> Zipping"
mkdir -p "$DIST"
rm -f "$ZIP"
# ditto keeps the signature, symlinks and extended attributes intact (plain `zip` can break them).
ditto -c -k --keepParent "$APP" "$ZIP"
echo "    $ZIP ($(du -h "$ZIP" | cut -f1))"
