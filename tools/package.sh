#!/bin/zsh
# Builds Folio for release and zips it: build/release/Folio-<version>.zip.
#
# Release builds are signed with the Apple Development certificate of team DY725KK25V in this Mac's keychain
# (Debug stays ad-hoc, so tests never touch the keychain). The signature stays the same from build to build,
# so Launch Services keeps Folio as the default app after an update. The app is not notarized: on another Mac,
# open it once, then allow it in System Settings › Privacy & Security.
#
# The first run may ask for the keychain password to use the certificate's key ("Always Allow" stops that).
set -euo pipefail
cd "$(dirname "$0")/.."

out=build/release
rm -rf "$out"
mkdir -p "$out"

xcodebuild -project Folio.xcodeproj -scheme Folio -configuration Release -destination 'platform=macOS' \
  -derivedDataPath "$out/DerivedData" build | grep -E "error:|warning: .*sign|BUILD" || true

app="$out/DerivedData/Build/Products/Release/Folio.app"
[[ -d "$app" ]] || { echo "build failed" >&2; exit 1; }
codesign --verify --strict --verbose=2 "$app"
codesign --display --verbose=2 "$app" 2>&1 | grep -E "^(Authority|TeamIdentifier)=" | head -2

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
zip="$out/Folio-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
echo "$zip"
