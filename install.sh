#!/bin/bash
# Puts Rasp on this Mac, or updates it:
#   curl -fsSL https://raw.githubusercontent.com/chrismathew3/rasp/main/install.sh | bash
# Takes it off again:
#   curl -fsSL https://raw.githubusercontent.com/chrismathew3/rasp/main/install.sh | bash -s -- --uninstall
#
# It needs no password, no Xcode and no Homebrew, and asks nothing.
#   RASP_FOLDER     where the app goes, instead of ~/Applications
#   RASP_DOWNLOAD   where Rasp.zip and Rasp.zip.sha256 come from: another version's page, or a folder on this Mac
#   RASP_OPEN=no    leaves Rasp closed afterwards

# The braces and the function make sure a download that was cut off does nothing at all.
{
rasp() {
  set -euo pipefail
  # The Mac's own tools, whatever else is installed. RASP_TOOLS is for tests.
  export PATH="${RASP_TOOLS:+$RASP_TOOLS:}/usr/bin:/bin:/usr/sbin:/sbin"
  public="io.github.chrismathew3.rasp"
  work="" next="" last="" app="" isNew=no isDone=no

  say() { printf '%s\n' "$@"; }
  fail() { printf '\n%s\n' "$*" >&2; exit 1; }
  short() { case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '%s' "$1" ;; esac; }
  idOf() { plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null || true; }
  versionOf() { plutil -extract CFBundleShortVersionString raw -o - "$1/Contents/Info.plist" 2>/dev/null || true; }
  # What macOS goes by when it decides whether an app is still the one that was allowed.
  identityOf() { codesign -d -r- "$1" 2>/dev/null | sed -n 's/^.*designated => //p' || true; }
  contentsOf() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p' || true; }

  # Whatever happens, nothing half-done stays behind, and the old app goes back if the new one didn't make it.
  tidy() {
    code=$?
    trap - EXIT INT TERM HUP
    if [ "$isDone" = no ]; then
      if [ "$isNew" = yes ]; then rm -rf "${app:?}"; fi
      if [ -n "$last" ] && [ -e "$last" ]; then mv "$last" "$app" && printf '%s\n' "The Rasp you had is back in place." >&2; fi
    elif [ -n "$last" ]; then rm -rf "${last:?}"; fi
    if [ -n "$next" ]; then rm -rf "${next:?}"; fi
    if [ -n "$work" ]; then rm -rf "${work:?}"; fi
    exit "$code"
  }
  trap tidy EXIT
  trap 'exit 130' INT TERM HUP

  # The app closes the way it does from its menu. $1 is the app that does the asking.
  close() {
    local code=0
    "$1/Contents/MacOS/Rasp" --quit </dev/null >/dev/null 2>&1 || code=$?
    case "$code" in
      0) ;;
      3) fail "Rasp is listening or recording right now, so nothing was changed. Stop it first, then run this again." ;;
      *) fail "Rasp is open and didn't close, so nothing was changed. Quit it from its icon in the menu bar, then run this again." ;;
    esac
  }

  # Has a second copy write down what's ready. It shows nothing and closes by itself, and this waits until it has.
  ask() {
    rm -f "$work/ready.json"
    open -n -g -W "$app" --args --doctor "$work/ready.json" </dev/null >/dev/null 2>&1 &
    local waiting=$!
    for _ in $(seq 1 120); do kill -0 "$waiting" 2>/dev/null || break; sleep 0.5; done
    kill "$waiting" 2>/dev/null || true
    wait "$waiting" 2>/dev/null || true
    [ -s "$work/ready.json" ]
  }
  isOpen() { [ -n "$(ps -axwwo command= | grep -Fx "$app/Contents/MacOS/Rasp")" ]; }

  [ "$(uname -s)" = Darwin ] || fail "Rasp only runs on a Mac."
  [ "$(id -u)" != 0 ] || fail "Run this without sudo. Rasp goes in your own Applications folder and needs no password."
  [ -n "${HOME:-}" ] || fail "HOME isn't set, so there's no telling where Rasp should go."

  folder="${RASP_FOLDER:-}"
  if [ -z "$folder" ]; then
    folder="$HOME/Applications"
    # Someone may have moved it there.
    if [ ! -e "$folder/Rasp.app" ] && [ "$(idOf /Applications/Rasp.app)" = "$public" ] && [ -w /Applications ]; then folder=/Applications; fi
  fi
  case "$folder" in /*) ;; *) folder="$PWD/$folder" ;; esac
  # The real place, without links, because that's how macOS lists it once it's open.
  if [ -d "$folder" ]; then folder="$(cd "$folder" && pwd -P)"; fi
  app="${folder%/}/Rasp.app"
  # An install that was killed halfway may have left the old app under another name.
  for stale in "${folder%/}"/.Rasp-*-*; do
    [ -e "$stale" ] || continue
    if [ -n "$(ps -o command= -p "${stale##*-}" 2>/dev/null | grep bash)" ]; then fail "Rasp is already being installed in $(short "$folder"). Wait for that to finish."; fi
    case "$stale" in *-last-*) if [ ! -e "$app" ]; then mv "$stale" "$app"; fi ;; esac
    rm -rf "${stale:?}" || true
  done
  had="$(idOf "$app")"

  case "${1:-}" in
    "") ;;
    --uninstall)
      if [ ! -e "$app" ]; then say "There's no Rasp in $(short "$folder")."
      else
        [ "$had" = "$public" ] || fail "The Rasp.app in $(short "$folder") isn't the one this installs (its id is ${had:-missing}), so it was left alone. You can drag it to the Trash yourself."
        close "$app"
        say "Clearing the permissions macOS has for Rasp ($public, no other app)."
        tccutil reset All "$public" </dev/null >/dev/null 2>&1 || true
        mv "$app" "${folder%/}/.Rasp-last-$$" || fail "macOS didn't let this remove $(short "$app"). Drag it to the Trash yourself."
        rm -rf "${folder:?}/.Rasp-last-$$" || true
        say "Rasp is gone from $(short "$folder")."
      fi
      kept="$HOME/Library/Application Support/Rasp"
      if [ -d "$HOME/Library/Application Support/Fluid Pill" ]; then kept="$HOME/Library/Application Support/Fluid Pill"; fi
      if [ -d "$kept" ]; then
        say "" "Your meetings, dictations, recordings and the speech model are still here:" "  $kept" "Delete that folder if you don't want them any more."
      fi
      say "If you saved API keys, they're in the Keychain Access app, under \"Rasp API keys\"."
      isDone=yes
      return 0 ;;
    *) fail "This takes no options, or --uninstall." ;;
  esac

  system="$(SYSTEM_VERSION_COMPAT=0 sw_vers -productVersion)"
  [ "${system%%.*}" -ge 26 ] || fail "Rasp needs macOS 26 or later, and this Mac has macOS $system. Update it in System Settings, under General > Software Update, then run this again."
  # Asks about the chip itself. A terminal running under Rosetta says it's an Intel Mac.
  [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ] || fail "Rasp needs a Mac with Apple silicon (M1 or later), and this one has an Intel processor."
  if [ -L "$app" ]; then fail "$(short "$app") is a link to somewhere else, so it was left alone. Move it away, then run this again."; fi
  if [ -e "$app" ] && [ -z "$had" ]; then fail "There's a Rasp.app in $(short "$folder") that isn't a whole app, so it was left alone. Move it to the Trash, then run this again."; fi

  from="${RASP_DOWNLOAD:-https://github.com/chrismathew3/rasp/releases/latest/download}"
  from="${from%/}"
  case "$from" in
    https://*) kind="=https" ;;
    http://127.0.0.1[:/]*|http://localhost[:/]*) kind="=http" ;;
    /*) kind="" ;;
    *) fail "RASP_DOWNLOAD has to start with https://, or be the whole path of a folder on this Mac." ;;
  esac
  other() { fail "The Rasp.app in $(short "$folder") is a different build (its id is $had, and this one is $1), so it was left alone. Move it away, or set RASP_FOLDER to another folder."; }
  if [ -z "${RASP_DOWNLOAD:-}" ] && [ -n "$had" ] && [ "$had" != "$public" ]; then other "$public"; fi

  mkdir -p "$folder" 2>/dev/null || fail "Couldn't make the folder $(short "$folder")."
  folder="$(cd "$folder" && pwd -P)"
  app="${folder%/}/Rasp.app"
  [ -w "$folder" ] || fail "This account can't put apps in $(short "$folder"). Set RASP_FOLDER to a folder it can write to."
  need=1000 why="The app is small, but its speech model can take 600 MB."
  if [ -n "$had" ]; then need=100 why="That's room for the new version beside the old one."; fi
  free=$(( $(df -Pk "$folder" | awk 'NR == 2 { print $4 }') / 1024 ))
  [ "$free" -ge "$need" ] || fail "Rasp needs $need MB of free space, and this Mac has $free MB. $why Free some up, then run this again."

  work="$(mktemp -d "${TMPDIR:-/tmp}/rasp.XXXXXX")"
  get() {
    local code=0
    if [ -z "$kind" ]; then cp "$from/$1" "$work/$1" 2>/dev/null || fail "There's no $1 in $from, so nothing was installed."; return; fi
    curl -fsSL --proto "$kind" --proto-redir "$kind" --connect-timeout 20 --speed-limit 1 --speed-time 60 --retry 2 -o "$work/$1" "$from/$1" </dev/null 2>/dev/null || code=$?
    case "$code" in
      0) ;;
      22|37) fail "There's no $1 at $from, so nothing was installed." ;;
      18|28|56|92) fail "The download was cut off, so nothing was installed. Run this again." ;;
      *) fail "Couldn't reach $from, so nothing was installed. Check your internet connection, then run this again. (curl says $code)" ;;
    esac
  }
  if [ -n "$kind" ]; then say "Downloading Rasp."; fi
  get Rasp.zip
  get Rasp.zip.sha256
  wanted="$(awk 'NR == 1 { print tolower($1) }' "$work/Rasp.zip.sha256")"
  sum="$(shasum -a 256 "$work/Rasp.zip" | awk '{ print $1 }')"
  case "$wanted" in *[!0-9a-f]*|"") wanted=unreadable ;; esac
  [ "$sum" = "$wanted" ] || fail "The download doesn't match its checksum, so nothing was installed. Run this again. If it happens twice, open an issue at https://github.com/chrismathew3/rasp/issues"

  mkdir "$work/new"
  new="$work/new/Rasp.app"
  ditto -x -k "$work/Rasp.zip" "$work/new" 2>/dev/null || fail "The download couldn't be unpacked, so nothing was installed. Run this again."
  if [ ! -d "$new" ] || [ -L "$new" ]; then fail "There's no Rasp.app in the download, so nothing was installed."; fi
  codesign --verify --deep --strict "$new" 2>/dev/null || fail "The app's signature is broken, so nothing was installed. Run this again."
  id="$(idOf "$new")" version="$(versionOf "$new")"
  if [ -z "${RASP_DOWNLOAD:-}" ] && [ "$id" != "$public" ]; then fail "The download isn't Rasp (its id is ${id:-missing}), so nothing was installed."; fi
  if [ -n "$had" ] && [ "$had" != "$id" ]; then other "$id"; fi

  if [ -n "$had" ] && codesign --verify --deep --strict "$app" 2>/dev/null && [ "$(contentsOf "$app")" = "$(contentsOf "$new")" ]; then
    say "This Mac already has it: Rasp $version, in $(short "$folder")."
  else
    close "$new"
    before="$(identityOf "$app")"
    next="${folder%/}/.Rasp-next-$$"
    ditto "$new" "$next" || fail "Couldn't copy Rasp to $(short "$folder"), so nothing was installed."
    if [ -n "$had" ]; then
      say "Replacing Rasp $(versionOf "$app") with $version."
      last="${folder%/}/.Rasp-last-$$"
      mv "$app" "$last" || fail "macOS didn't let this replace $(short "$app"). Quit Rasp, drag it to the Trash yourself, then run this again."
    fi
    isNew=yes
    mv "$next" "$app" || fail "Couldn't put Rasp in $(short "$folder")."
    ask || fail "The new Rasp didn't start on this Mac, so it wasn't kept. If you're connected over SSH, run this on the Mac itself. Otherwise please open an issue at https://github.com/chrismathew3/rasp/issues"
    # From here on it works, so there's nothing to go back to.
    isDone=yes

    if [ "$before" != "$(identityOf "$app")" ]; then
      # Otherwise the switches in System Settings stay on for the old version and do nothing for this one.
      if [ -n "$had" ]; then say "macOS takes this version for a new app. Clearing the permissions of the old one ($id, no other app), so you can allow this one."
      else say "Clearing any permissions left from an older Rasp ($id, no other app)."; fi
      tccutil reset All "$id" </dev/null >/dev/null 2>&1 || [ -z "$had" ] || say "macOS didn't clear them. If a switch is on and Rasp still can't use it, take Rasp off that list with the minus button and allow it again."
    fi
  fi
  isDone=yes

  say ""
  if [ "${RASP_OPEN:-yes}" = no ]; then say "Rasp $version is in $(short "$folder"). Open it from there."
  else
    open "$app" </dev/null >/dev/null 2>&1 || true
    # A busy Mac can take a while to open it. After that it has to stay.
    for _ in $(seq 1 40); do if isOpen; then break; fi; sleep 0.5; done
    sleep 3
    isOpen || fail "Rasp $version is in $(short "$folder"), but it didn't stay open. Open it from there. If it closes again, please open an issue at https://github.com/chrismathew3/rasp/issues"
    say "Rasp $version is in $(short "$folder"), and it's open. Its icon is in the menu bar."
  fi
  ask || true
  count=0
  for check in microphone accessibility speechModel callSound calendar tidyingAI notesAI; do
    [ "$(plutil -extract "checks.$check.ready" raw -o - "$work/ready.json" 2>/dev/null)" = false ] || continue
    step="$(plutil -extract "checks.$check.next" raw -o - "$work/ready.json" 2>/dev/null)" || continue
    if [ "$count" = 0 ]; then say "" "What's left is yours to do:"; fi
    count=$((count + 1))
    say "  $count. $step"
  done
  say "" "Then hold fn, say something and let go." "To update Rasp, run the same line again."
}
rasp "$@"
}
