#!/bin/bash
# Tries install.sh against everything that can go wrong, with a built app and a server on this Mac:
#   ./scripts/test-install.sh Rasp.app          never opens the app itself, only the copies that check something and close
#   ./scripts/test-install.sh Rasp.app --open   also opens it, updates it while it's open, and closes it again
# Everything goes in a temporary folder, the app's library too. It needs Xcode, for its stand-ins.
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
built="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
opens="${2:-}"
scratch="$(cd "$(mktemp -d)" && pwd -P)"
[ -n "$scratch" ] || exit 1
id="$(plutil -extract CFBundleIdentifier raw -o - "$built/Contents/Info.plist")"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$built/Contents/Info.plist")"
place="$scratch/my apps" tools="$scratch/tools" served="$scratch/served" home="$scratch/home" calls="$scratch/calls"
mkdir -p "$tools" "$served/good" "$home"
passed=0 failed=0 out="" code=0

# Stand-ins. RASP_TOOLS puts them in front of the Mac's own.
stand() { printf '#!/bin/bash\n%s\n' "$2" > "$tools/$1"; chmod +x "$tools/$1"; }
extra="${RASP_TOOLS:-}"
usual() {
  rm -f "${tools:?}"/*
  # The real library and settings are never opened: the app gets a home and a temporary folder of its own.
  stand open "exec /usr/bin/open --env CFFIXED_USER_HOME='$home' --env TMPDIR='$home' \"\$@\""
  stand tccutil "echo \"tccutil \$*\" >> '$calls'; exec /usr/bin/tccutil \"\$@\""
  : > "$calls"
}
export RASP_TOOLS="$tools${extra:+:$extra}"
# The installer, as someone would run it: read from a pipe.
run() { out="$(/bin/bash < "$here/install.sh" 2>&1)"; code=$?; }
from() { export RASP_DOWNLOAD="$address/$1"; }

ok() { passed=$((passed + 1)); echo "  ok    $1"; }
bad() { failed=$((failed + 1)); echo "  FAIL  $1"; printf '%s\n' "$out" | sed 's/^/          /'; }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name (it left with $code)"; fi; }
says() { [ "$code" = "$1" ] && printf '%s' "$out" | grep -Fq -- "$2"; }
hash() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
is() { [ "$(plutil -extract CFBundleShortVersionString raw -o - "$place/Rasp.app/Contents/Info.plist" 2>/dev/null)" = "$1" ] && codesign --verify --deep --strict "$place/Rasp.app"; }
clean() { [ -z "$(ls -A "$place" | grep -v '^Rasp.app$')" ] && [ -z "$(ls -d "$scratch"/tmp/rasp.* 2>/dev/null)" ]; }
# The failed run said why, left the old app alone and cleaned up.
kept() { says 1 "$1" && is 0.9 && clean; }
none() { says 1 "$1" && [ ! -e "$place/Rasp.app" ] && { [ ! -d "$place" ] || clean; }; }
running() { ps -axwwo pid=,command= | awk -v app="$place/Rasp.app/Contents/MacOS/Rasp" '{ pid = $1; sub(/^ *[0-9]+ /, ""); if ($0 == app) print pid }'; }

# make <where> <version> [id] [program]: a copy of the app that differs in that
make() {
  rm -rf "${1:?}"; mkdir -p "$(dirname "$1")"; ditto "$built" "$1"
  plutil -replace CFBundleShortVersionString -string "$2" "$1/Contents/Info.plist"
  [ -z "${3:-}" ] || plutil -replace CFBundleIdentifier -string "$3" "$1/Contents/Info.plist"
  [ -z "${4:-}" ] || cp "$4" "$1/Contents/MacOS/Rasp"
  codesign --force --sign - "$1" 2>/dev/null
}
serve() { mkdir -p "$served/$1"; rm -f "${served:?}/$1/Rasp.zip"; ditto -c -k --keepParent "$2" "$served/$1/Rasp.zip"; sums "$1"; }
sums() { (cd "$served/$1" && shasum -a 256 Rasp.zip > Rasp.zip.sha256); }
old() { make "$place/Rasp.app" 0.9; }
nothing() { rm -rf "${place:?}/Rasp.app"; rmdir "$place"; }

export TMPDIR="$scratch/tmp" RASP_FOLDER="$place"; mkdir -p "$TMPDIR"
cat > "$scratch/server.py" <<'PY'
import http.server, os, sys
class Files(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_GET(self):
        if self.path.startswith("/moved/"):  # GitHub answers with another address too
            self.send_response(302); self.send_header("Location", self.path[6:]); self.end_headers(); return
        if self.path == "/cut/Rasp.zip":
            data = open("good/Rasp.zip", "rb").read()
            self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers()
            self.wfile.write(data[:len(data) // 2]); return
        super().do_GET()
os.chdir(sys.argv[1])
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Files)
print(server.server_port, flush=True)
server.serve_forever()
PY
python3 -I "$scratch/server.py" "$served" > "$scratch/port" &
server=$!
finish() {
  kill "$server" 2>/dev/null; wait "$server" 2>/dev/null
  pkill -f "$scratch/" 2>/dev/null
  echo "Its files are in $scratch"
}
trap finish EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$scratch/port" ] && break; sleep 0.5; done
address="http://127.0.0.1:$(cat "$scratch/port")"
serve good "$built"
export RASP_OPEN=no

echo "Installing"
usual; from good; run
check "a new install, in a folder with a space" says 0 "is in $place"
check "it's the same app, and nothing is left behind" eval 'is "$version" && [ "$(hash "$place/Rasp.app")" = "$(hash "$built")" ] && clean'
check "it says what's left to do" eval 'printf "%s" "$out" | grep -q "1. .*Microphone"'
: > "$calls"; before="$(stat -f %i "$place/Rasp.app")"; run
check "a second time changes nothing" eval 'says 0 "This Mac already has it" && [ ! -s "$calls" ] && [ "$(stat -f %i "$place/Rasp.app")" = "$before" ]'
usual; old; run
check "an update replaces the old one" eval 'says 0 "Replacing Rasp 0.9 with $version" && is "$version" && clean'
check "it clears the permissions of this id only, and says so first" eval '[ "$(cat "$calls")" = "tccutil reset All $id" ] && printf "%s" "$out" | grep -q "Clearing the permissions of the old one ($id"'
old; from moved/good; run; check "through an address that moved" eval 'says 0 "Replacing" && is "$version"'
old; export RASP_DOWNLOAD="$served/good"; run; check "from a folder on this Mac" eval 'says 0 "Replacing" && is "$version"'

echo "Downloads that go wrong"
old; from cut; mkdir -p "$served/cut"; cp "$served/good/Rasp.zip.sha256" "$served/cut/"; run; check "cut off" kept "The download was cut off"
mkdir -p "$served/wrong"; cp "$served/good/Rasp.zip" "$served/wrong/"; printf '%064d  Rasp.zip\n' 0 > "$served/wrong/Rasp.zip.sha256"
from wrong; run; check "a wrong checksum" kept "doesn't match its checksum"
echo '<html>Not found</html>' > "$served/wrong/Rasp.zip.sha256"; run; check "a checksum that isn't one" kept "doesn't match its checksum"
: > "$served/wrong/Rasp.zip.sha256"; run; check "an empty checksum" kept "doesn't match its checksum"
from nothing; run; check "no release there" kept "There's no Rasp.zip at"
export RASP_DOWNLOAD="http://127.0.0.1:9"; run; check "no network" kept "Couldn't reach"
export RASP_DOWNLOAD="http://example.com/rasp"; run; check "an address without https" kept "has to start with https://"
nothing; from cut; run; check "cut off, on a Mac without Rasp" none "The download was cut off"
old
make "$scratch/broken/Rasp.app" 2.0; echo changed >> "$scratch/broken/Rasp.app/Contents/Resources/Licenses/Rasp.txt"
serve broken "$scratch/broken/Rasp.app"; from broken; run; check "an app that was changed after signing" kept "signature is broken"
mkdir -p "$served/empty" "$scratch/other"; echo hello > "$scratch/other/readme"; ditto -c -k "$scratch/other" "$served/empty/Rasp.zip"; sums empty
from empty; run; check "a zip without Rasp in it" kept "There's no Rasp.app in the download"
echo "not a zip" > "$served/empty/Rasp.zip"; sums empty; run; check "something that isn't a zip" kept "couldn't be unpacked"
unset RASP_DOWNLOAD; stand curl 'while [ $# -gt 1 ]; do [ "$1" = -o ] && to="$2"; shift; done; cp "'"$served"'/fake/$(basename "$1")" "$to"'
make "$scratch/fake/Rasp.app" 2.0 com.example.other; serve fake "$scratch/fake/Rasp.app"
if [ "$id" = io.github.chrismathew3.rasp ]; then run; check "another app under Rasp's name" kept "The download isn't Rasp"; fi

echo "Apps that don't start"
# They answer --quit, which is the one with a single argument, and nothing else.
printf 'int main(int n, char **v){return n == 2 ? 0 : 1;}' > "$scratch/no.c"; printf '#include <unistd.h>\nint main(int n, char **v){if (n == 2) return 0; sleep(90);}' > "$scratch/stuck.c"
for each in no stuck; do xcrun clang -o "$scratch/$each" "$scratch/$each.c"; make "$scratch/$each.d/Rasp.app" 2.0 "" "$scratch/$each"; serve "$each" "$scratch/$each.d/Rasp.app"; done
usual; old; from no; run; check "the old one comes back" eval 'kept "start on this Mac" && printf "%s" "$out" | grep -q "back in place" && [ ! -s "$calls" ]'
nothing; run; check "on a Mac without Rasp, nothing stays" none "start on this Mac"
old; from stuck; /bin/bash < "$here/install.sh" > "$scratch/log" 2>&1 & installer=$!
for _ in $(seq 1 60); do is 2.0 2>/dev/null && break; sleep 0.25; done
out="$(/bin/bash < "$here/install.sh" 2>&1)"; code=$?
check "two at once" says 1 "Rasp is already being installed"
kill -TERM "$installer"; wait "$installer"; code=$?; out="$(cat "$scratch/log")"
pkill -f "$place/Rasp.app/Contents/MacOS/Rasp"
check "stopped halfway" eval '[ "$code" = 130 ] && is 0.9 && clean'
mv "$place/Rasp.app" "$place/.Rasp-last-99999999"; mkdir "$place/.Rasp-next-99999999"; from nothing; run
check "killed halfway last time" kept "There's no Rasp.zip"

echo "Macs that can't"
usual; from good
stand sw_vers 'echo 15.6'; run; check "an older macOS" kept "this Mac has macOS 15.6"
usual; stand sysctl 'exit 1'; run; check "an Intel processor" kept "needs a Mac with Apple silicon"
usual; stand df 'printf "Filesystem 1024-blocks Used Available\n/dev/disk1 9 9 51200\n"'; run; check "too little space" kept "this Mac has 50 MB"
usual; stand id 'echo 0'; run; check "with sudo" kept "without sudo"
usual; chmod a-w "$place"; run; check "a folder it can't write to" eval 'says 1 "put apps in" && is 0.9'; chmod u+w "$place"

echo "Another Rasp.app in its place"
make "$place/Rasp.app" 0.9 com.example.mine; run; check "with another id" kept "is a different build (its id is com.example.mine"
rm -rf "${place:?}/Rasp.app"; mkdir "$place/Rasp.app"; run; check "that isn't an app" says 1 "isn't a whole app"
rmdir "$place/Rasp.app"; ln -s "$built" "$place/Rasp.app"; run; check "that's a link" eval 'says 1 "is a link" && [ -L "$place/Rasp.app" ]'; rm "${place:?}/Rasp.app"; rmdir "$place"

echo "A script that was cut off"
size="$(stat -f %z "$here/install.sh")"; ran=0; tried=0
for n in $(seq 1 61 $((size - 200))) $(seq $((size - 200)) $((size - 3))); do
  head -c "$n" "$here/install.sh" | HOME="$scratch/nobody" /bin/bash >"$scratch/log" 2>/dev/null
  tried=$((tried + 1)); if [ -s "$scratch/log" ] || [ -e "$place" ] || [ -e "$scratch/nobody" ]; then ran=$((ran + 1)); out="It ran when cut after $n bytes"; fi
done
check "does nothing, wherever it's cut ($tried places)" [ "$ran" = 0 ]

if [ "$opens" = --open ]; then
  echo "While it's open"
  export RASP_OPEN=yes
  usual; from good; run
  check "it opens" eval 'says 0 "open. Its icon" && [ -n "$(running)" ]'
  sleep 20; first="$(running)"
  check "it's still open after 20 seconds, in a library of its own" eval '[ -n "$first" ] && [ -d "$home/Library/Application Support/Rasp" ]'
  run; check "a second time leaves it open" eval 'says 0 "already has it" && [ "$(running)" = "$first" ]'
  make "$scratch/newer/Rasp.app" 2.0; serve newer "$scratch/newer/Rasp.app"; from newer
  defaults write "$id" RecordingProcess -int "$first"; run
  check "it won't interrupt a recording" eval 'says 1 "listening or recording right now" && is "$version" && clean && [ "$(running)" = "$first" ]'
  if [ "$id" = io.github.chrismathew3.rasp ]; then
    out="$(/bin/bash -s -- --uninstall < "$here/install.sh" 2>&1)"; code=$?
    check "or be removed during one" eval 'says 1 "listening or recording right now" && is "$version" && [ "$(running)" = "$first" ]'
  fi
  defaults delete "$id" RecordingProcess; run; second="$(running)"
  check "an update closes it and opens the new one" eval 'says 0 "Replacing Rasp $version with 2.0" && is 2.0 && [ -n "$second" ] && [ "$second" != "$first" ]'
fi

if [ "$id" = io.github.chrismathew3.rasp ]; then
  echo "Uninstalling"
  usual; export HOME="$scratch/someone"; mkdir -p "$HOME/Library/Application Support/Rasp"
  remove() { out="$(/bin/bash -s -- --uninstall < "$here/install.sh" 2>&1)"; code=$?; }
  [ -e "$place/Rasp.app" ] || old
  remove; check "it's gone, and the meetings aren't" eval 'says 0 "$HOME/Library/Application Support/Rasp" && [ ! -e "$place/Rasp.app" ] && clean && [ -d "$HOME/Library/Application Support/Rasp" ]'
  check "it isn't running any more" eval '[ -z "$(running)" ]'
  check "it cleared the permissions of this id only" eval '[ "$(cat "$calls")" = "tccutil reset All $id" ]'
  remove; check "a second time" says 0 "There's no Rasp in"
  make "$place/Rasp.app" 0.9 com.example.mine; remove; check "never another app" kept "isn't the one this installs"
fi

echo
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
