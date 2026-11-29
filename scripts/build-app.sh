#!/usr/bin/env bash
# Builds RePhaze.app (needed for notifications and "Open at login").
# Usage: scripts/build-app.sh [--universal]
#   --universal  also build for Intel Macs (one app that runs on Apple silicon and Intel)
#
# Signing:
#   By default the app gets an ad-hoc signature, which runs on this Mac.
#   For a public release, set CODESIGN_IDENTITY to your Developer ID, for example:
#     CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-app.sh
#   That signs with the hardened runtime and a secure timestamp, as notarization requires.
#   RePhaze needs no entitlements.
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=0
[[ "${1:-}" == "--universal" ]] && UNIVERSAL=1

APP="build/RePhaze.app"

# Keep this Mac's folder paths (which can include your username) out of the app.
# Only the Sources folder is mapped: mapping the whole project folder would also rewrite
# the paths to Swift's prebuilt module files in .build, and the compiler couldn't find them.
if swiftc -help-hidden 2>/dev/null | grep -q -- "-file-prefix-map"; then
    PREFIX_MAP=(-Xswiftc -file-prefix-map -Xswiftc "$PWD/Sources=Sources")
else
    PREFIX_MAP=(-Xswiftc -debug-prefix-map -Xswiftc "$PWD/Sources=Sources")
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [[ $UNIVERSAL == 1 ]]; then
    for ARCH in arm64 x86_64; do
        swift build -c release --triple "$ARCH-apple-macosx13.0" "${PREFIX_MAP[@]}"
    done
    ARM_BIN="$(swift build -c release --triple arm64-apple-macosx13.0 --show-bin-path)/Rephaze"
    X86_BIN="$(swift build -c release --triple x86_64-apple-macosx13.0 --show-bin-path)/Rephaze"
    lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP/Contents/MacOS/Rephaze"
else
    swift build -c release "${PREFIX_MAP[@]}"
    cp "$(swift build -c release --show-bin-path)/Rephaze" "$APP/Contents/MacOS/Rephaze"
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"
# The app icon and the menu bar icons (sources for all three are in Resources/icon-source).
cp Resources/AppIcon.icns Resources/MenuBarIcon.pdf Resources/MenuBarIconAlert.pdf "$APP/Contents/Resources/"
cp LICENSE "$APP/Contents/Resources/LICENSE"   # MIT requires the notice to travel with the app

# Remove local symbol names from the binary (smaller, and less build detail shipped).
strip -Sx "$APP/Contents/MacOS/Rephaze"

# Strip extended attributes (e.g. a quarantine flag copied from a downloaded folder);
# codesign refuses to sign bundles that carry them.
xattr -cr "$APP"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP"
    codesign --verify --strict --verbose=2 "$APP"
    echo "Signed with: $CODESIGN_IDENTITY (hardened runtime)"
else
    # Ad-hoc signature so macOS will run it on this Mac.
    codesign --force --sign - "$APP"
fi

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Rephaze"))"
echo "Run with: open $APP"
