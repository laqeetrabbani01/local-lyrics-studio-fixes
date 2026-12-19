#!/usr/bin/env bash
# The API half of the Spotify test (spotify.mjs) against the app's plain server with a pretend Spotify install, on
# any OS with Node 22: spotify-local.sh <the app's source folder, e.g. ~/local-lyrics-studio/app> [dump folder] [port]
#   dump folder: a real Spotify's xpui.spa + v8_context_snapshot.bin(.gz) (e.g. the private repo's dump-win branch);
#   without one, the made-up Spotify of the app's own tests.
# Everything goes in $SPOT_LOCAL (default /tmp/spot-local, emptied first): app data, library, pretend Spotify, results.
# The plain server has no 1-minute watcher (that's in the desktop app), so the "heals by itself" check is skipped here.
set -euo pipefail
APP="$(cd "${1:?the app folder (with server/standalone.js)}" && pwd)"
DUMP="${2:-}"
PORT="${3:-8765}" # (smoke.mjs health looks on 8765-8774)
HERE="$(cd "$(dirname "$0")" && pwd)"
T="${SPOT_LOCAL:-/tmp/spot-local}"
case "$T" in /tmp/*) ;; *) echo "SPOT_LOCAL must be under /tmp" >&2; exit 2 ;; esac
rm -rf "$T"; mkdir -p "$T/user"
export HOME="$T/user" LLS_HOME="$T/home" LLS_LIBRARY="$T/user/Music/Local Lyrics" SMOKE_OUT="$T/out"
export LLS_APP_VERSION="$(node -p "require('$APP/package.json').version")"
# no internet lookups for a patch fix (a made-up address that refuses at once)
export LLS_PATCHES_URL="${LLS_PATCHES_URL:-http://127.0.0.1:9/patches.json}"
SP="$HERE/spotify.mjs"
V="$( [ -n "$DUMP" ] && [ -f "$DUMP/version.txt" ] && grep -m1 -oE 'ProductVersion *: *[0-9.]+' "$DUMP/version.txt" | grep -oE '[0-9.]+$' || echo 1.3.6.1921)"
export LLS_SPOTIFY_LAYOUT="$(node "$SP" fake --dir "$T/Spotify" ${DUMP:+--from "$DUMP"} --version "$V")"
start() { (cd "$APP" && exec node server/standalone.js "$PORT" >>"$T/server.log" 2>&1) & SERVER=$!; }
stop() { kill -TERM "$SERVER" 2>/dev/null || true; wait "$SERVER" 2>/dev/null || true; }
trap stop EXIT
start
SMOKE_PHASE=start node "$HERE/smoke.mjs" health --version "$LLS_APP_VERSION" --desktop false --ffmpeg any --timeout 30 || true
SMOKE_PHASE="before" node "$SP" pristine --expect-version "$V" || true
SMOKE_PHASE="turn on" node "$SP" turn-on --label "turned on" || true
SMOKE_PHASE="update 1" node "$SP" update --as pristine || true
SMOKE_PHASE="update 1" node "$SP" wait-healed --expect plain || true
SMOKE_PHASE="update 1" node "$SP" heal --label "healed" || true
SMOKE_PHASE="update 2" node "$SP" update --as unpacked || true
SMOKE_PHASE="update 2" node "$SP" put-back --label "put back (unpacked)" || true
SMOKE_PHASE="update 3" node "$SP" update --as pristine || true
SMOKE_PHASE="update 3" node "$SP" heal --label "healed again" || true
SMOKE_PHASE="undo" node "$SP" undo || true
stop
rc=0; node "$HERE/smoke.mjs" summary --title "Spotify patching, plain server $LLS_APP_VERSION, pretend Spotify $V (local)" || rc=1
echo "(results in $T)"; exit $rc
