#!/usr/bin/env bash
# Builds RePhaze.app and packages it as a disk image for installing on other Macs.
# Usage: scripts/make-dmg.sh [--universal]
#   --universal  include Intel support, for testing on Intel Macs
#
# The result is build/RePhaze-<version>.dmg. Opening it shows RePhaze and a shortcut to
# Applications: drag one onto the other to install.
#
# Published releases (from 0.4.7) are signed with a Developer ID and notarized.
# Without the two variables below, the build is ad-hoc signed: fine for your own Mac,
# but other Macs block its first launch (System Settings → Privacy & Security → Open Anyway).
#
# Release build (Developer ID):
#   1. Save notarization credentials once:
#        xcrun notarytool store-credentials rephaze-notary --apple-id YOU@example.com --team-id TEAMID
#   2. Build, sign, notarize and staple:
#        CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#        NOTARY_PROFILE=rephaze-notary sh scripts/make-dmg.sh
#   Build on a Mac-formatted drive (APFS): signing breaks on exFAT/FAT drives.
set -euo pipefail
cd "$(dirname "$0")/.."

bash scripts/build-app.sh "${1:-}"   # via bash: works even if the file lost its executable bit

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
STAGE="build/dmg-stage"
DMG="build/RePhaze-$VERSION.dmg"

rm -rf "$STAGE" "$DMG"

# Release builds: notarize and staple the app itself first, so it carries its own ticket and
# opens without a check even on a Mac that's offline the first time it's launched.
if [[ -n "${CODESIGN_IDENTITY:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
    ZIP="build/RePhaze-notarize.zip"
    # Don't leave the upload copy behind if notarizing fails or is stopped partway.
    trap 'rm -f "$ZIP"' EXIT
    rm -f "$ZIP"
    ditto -c -k --keepParent build/RePhaze.app "$ZIP"
    echo "Notarizing the app (this can take a few minutes)..."
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple build/RePhaze.app
    rm -f "$ZIP"
fi

mkdir -p "$STAGE"
cp -R build/RePhaze.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
find "$STAGE" -name .DS_Store -delete

# macOS 27 replaces `hdiutil create` with `diskutil image create`; fall back on older versions.
if diskutil image create from --help >/dev/null 2>&1; then
    diskutil image create from --format ULFO --volumeName "RePhaze $VERSION" "$STAGE" "$DMG" >/dev/null
else
    hdiutil create -volname "RePhaze $VERSION" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
fi
rm -rf "$STAGE"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$DMG"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        echo "Notarizing the disk image (this can take a few minutes)..."
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
        spctl --assess --type open --context context:primary-signature --verbose "$DMG"
    else
        echo "Signed but not notarized: set NOTARY_PROFILE to notarize."
    fi
fi

# A copy with a fixed name for GitHub Releases, so the website's link
# (.../releases/latest/download/RePhaze.dmg) always gets the newest version.
cp "$DMG" build/RePhaze.dmg

echo "Created $DMG"
echo "Upload build/RePhaze.dmg to the GitHub release (keep that exact name)."
echo "SHA-256: $(shasum -a 256 build/RePhaze.dmg | cut -d' ' -f1)"
