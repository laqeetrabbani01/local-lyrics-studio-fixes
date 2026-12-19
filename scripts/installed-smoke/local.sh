#!/usr/bin/env bash
# The API half of the installed-app test against the app's plain server (no Electron, any OS with Node 22), to try
# smoke.mjs out: local.sh <the app's source folder, e.g. ~/local-lyrics-studio/app> [port]
# Everything goes in a new temp folder (its own app data, library and home); nothing of yours is touched.
set -euo pipefail
APP="$(cd "${1:?the app folder (with server/standalone.js)}" && pwd)"
PORT="${2:-8765}"
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/smoke-local.XXXXXX")"
mkdir -p "$T/user"
export HOME="$T/user" LLS_HOME="$T/home" LLS_LIBRARY="$T/user/Music/Local Lyrics" SMOKE_OUT="$T/out"
export LLS_APP_VERSION="$(node -p "require('$APP/package.json').version")"
start() { (cd "$APP" && exec node server/standalone.js "$PORT" >>"$T/server.log" 2>&1) & SERVER=$!; }
stop() { kill -TERM "$SERVER" 2>/dev/null || true; wait "$SERVER" 2>/dev/null || true; }
trap stop EXIT
S="$HERE/smoke.mjs"
SMOKE_PHASE=before node "$S" fresh-home
start
SMOKE_PHASE="first start" node "$S" health --version "$LLS_APP_VERSION" --desktop false --timeout 30
SMOKE_PHASE="first start" node "$S" api ${MP3:+--mp3 "$MP3"}
stop
start
SMOKE_PHASE=restart node "$S" health --version "$LLS_APP_VERSION" --desktop false --timeout 30
SMOKE_PHASE=restart node "$S" verify --label "after restart"
stop
rc=0; node "$S" summary --title "plain server $LLS_APP_VERSION (local)" || rc=1
echo "(results in $T)"; exit $rc
