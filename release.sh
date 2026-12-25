#!/bin/bash
# Makes Rasp.zip and Rasp.zip.sha256, the two files install.sh downloads: ./release.sh [notarytool profile]
# The profile is a name in your Keychain. Make one once with: xcrun notarytool store-credentials <name>
# On GitHub, .github/workflows/release.yml runs this when a version tag is pushed.
set -euo pipefail
cd "$(dirname "$0")"
profile="${1:-}"
./build.sh --release
pack() { rm -f Rasp.zip; ditto -c -k --keepParent Rasp.app Rasp.zip; shasum -a 256 Rasp.zip > Rasp.zip.sha256; }
version="$(plutil -extract CFBundleShortVersionString raw Rasp.app/Contents/Info.plist)"
identity="$(security find-identity -v -p codesigning | sed -n 's/.* \([[:xdigit:]]\{40\}\) "Developer ID Application:.*/\1/p' | head -1)"
if [ -z "$identity" ]; then
  pack
  echo "Made Rasp.zip $version, signed ad hoc, because this Mac has no Developer ID certificate. Apple hasn't checked it, so macOS"
  echo "won't open a copy that was downloaded in a browser. install.sh can install it."
  exit 0
fi
codesign --force --options runtime --timestamp --entitlements Pill.entitlements --sign "$identity" Rasp.app
codesign --verify --strict Rasp.app
pack
if [ -z "$profile" ]; then
  echo "Made Rasp.zip $version, signed with a Developer ID but not notarized. Pass a notarytool profile to finish it: ./release.sh <profile>"
  exit 0
fi
xcrun notarytool submit Rasp.zip --keychain-profile "$profile" --wait
# Fails if Apple said no, so nothing that was turned down gets packed again.
xcrun stapler staple Rasp.app
xcrun stapler validate Rasp.app
pack
echo "Made Rasp.zip $version, signed and notarized"
