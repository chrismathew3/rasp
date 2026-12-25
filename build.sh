#!/bin/bash
# Tests, builds and signs "Rasp.app" in this folder. Add --install to put it in ~/Applications and open it.
# To use a bundle id of your own, put RASP_BUNDLE_ID=com.example.rasp in a file called local.env. Git ignores it.
set -euo pipefail
cd "$(dirname "$0")"
stop() { printf '%s\n' "$*" >&2; exit 1; }
case "${1:-}" in ""|--install|--release) ;; *) stop "This takes --install, or nothing." ;; esac

# Says what's missing before anything is built.
system="$(SYSTEM_VERSION_COMPAT=0 sw_vers -productVersion)"
[ "${system%%.*}" -ge 26 ] || stop "Rasp needs macOS 26 or later, and this Mac has macOS $system."
[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] || stop "Rasp needs a Mac with Apple silicon (M1 or later)."
if ! xcode="$(xcodebuild -version 2>&1)"; then
  # Xcode is there, but this Mac is set to the smaller Command Line Tools, which can't build SwiftUI's macros. This run uses Xcode.
  [ -d /Applications/Xcode.app ] || stop "Building Rasp needs Xcode 26 or later, from the App Store. The Command Line Tools aren't enough. To use Rasp without Xcode, see the README."
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  xcode="$(xcodebuild -version 2>&1)" || stop "Xcode isn't ready. Open it once, let it finish, then run this again."
fi
xcode="$(printf '%s\n' "$xcode" | sed -n 's/^Xcode //p')"
[ "${xcode%%.*}" -ge 26 ] || stop "Building Rasp needs Xcode 26 or later, and this Mac is using Xcode $xcode."
xcodebuild -license check >/dev/null 2>&1 || stop "Xcode's licence hasn't been accepted yet. Open Xcode once and agree to it, then run this again."

# A release always has the public id, whatever this Mac uses.
[ "${1:-}" != "--release" ] && [ -f local.env ] && . ./local.env
# Every package's tests at the same time. Any failure stops here.
logs="$(mktemp -d)"; running=()
echo "Running the tests. The first time takes a few minutes."
for package in PillCore Engines Library Meetings Parakeet; do
  (cd "Packages/$package" && swift test --jobs 2 > "$logs/$package" 2>&1) & running+=("$!:$package")
done
for each in "${running[@]}"; do
  wait "${each%%:*}" || {
    echo "${each#*:} failed:" >&2
    grep -aE 'error:|recorded an issue' "$logs/${each#*:}" | head -20 >&2 || tail -20 "$logs/${each#*:}" >&2
    stop "The whole log is in $logs/${each#*:}"
  }
  echo "${each#*:}: $(tail -1 "$logs/${each#*:}" | sed 's/.*Test run/Test run/')"
done
echo "Building Rasp."
swift build -c release --jobs 4 > "$logs/Rasp" 2>&1 || { grep -a 'error:' "$logs/Rasp" | head -20 >&2; stop "The build failed. The whole log is in $logs/Rasp"; }
rm -rf Rasp.app
app="$PWD/Rasp.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Licenses"
cp Info.plist "$app/Contents/Info.plist"
[ -z "${RASP_BUNDLE_ID:-}" ] || plutil -replace CFBundleIdentifier -string "$RASP_BUNDLE_ID" "$app/Contents/Info.plist"
id="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
cp .build/release/Rasp "$app/Contents/MacOS/Rasp"
# The licences that have to go with every copy. THIRD_PARTY.md says why.
fluid=".build/checkouts/FluidAudio"
install -m 644 LICENSE "$app/Contents/Resources/Licenses/Rasp.txt"
install -m 644 THIRD_PARTY.md "$app/Contents/Resources/Licenses/THIRD_PARTY.md"
install -m 644 "$fluid/LICENSE" "$app/Contents/Resources/Licenses/FluidAudio.txt"
install -m 644 "$fluid/ThirdPartyLicenses/fastcluster-LICENSE.md" "$app/Contents/Resources/Licenses/fastcluster.txt"
set="$(mktemp -d)/Rasp.iconset"
.build/release/Rasp --icon "$set"
iconutil -c icns "$set" -o "$app/Contents/Resources/Rasp.icns"
# The same certificate every time, so macOS remembers the permissions after a rebuild. A release gets its own in release.sh.
identity=""
[ "${1:-}" = "--release" ] || identity="$(security find-identity -v -p codesigning | sed -n 's/.* \([[:xdigit:]]\{40\}\) "Apple Development:.*/\1/p' | head -1)"
codesign --force --options runtime --entitlements Pill.entitlements --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
echo "Built Rasp.app as $id"
if [ -n "$identity" ]; then
  echo "Signed: Apple Development"
elif [ "${1:-}" != "--release" ]; then
  echo "Signed: ad hoc, because this Mac has no Apple Development certificate. The app works, but macOS sees every rebuild as a new"
  echo "app, so you have to allow the microphone, Accessibility and the rest again each time. A free Apple Account in Xcode fixes that:"
  echo "Xcode > Settings > Accounts > Manage Certificates > + > Apple Development."
fi
if [ "${1:-}" = "--install" ]; then
  # The same way in as a download, so it won't interrupt a recording, and the old one comes back if anything goes wrong.
  made="$(mktemp -d)"
  ditto -c -k --keepParent "$app" "$made/Rasp.zip"
  (cd "$made" && shasum -a 256 Rasp.zip > Rasp.zip.sha256)
  RASP_DOWNLOAD="$made" ./install.sh || { rm -rf "$made"; exit 1; }
  rm -rf "$made"
fi
