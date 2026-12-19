#!/usr/bin/env bash
# The Mac half of the Spotify test: the real Spotify, installed and run like a person's (spotify.mjs does the checks).
#
#   spotify-mac.sh install                 the latest Spotify from Spotify's own download (the .dmg), into /Applications
#   spotify-mac.sh launch <secs> <label> [patched]
#                                          start it (it can't sign in here), see it's still running after <secs>, no
#                                          crash report; what its window loaded if it lets us look; its log; quit it
#   spotify-mac.sh quit                    Spotify closed (everything of it)
#   spotify-mac.sh tcc-allow               try to allow Local Lyrics under App Management (Privacy & Security), the
#                                          way a person would in System Settings, by writing the TCC database
#
# Env: SMOKE_OUT, SMOKE_PHASE (as smoke.mjs).
set -o pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${SMOKE_OUT:-$PWD/smoke-out}"
mkdir -p "$OUT"
SPOTIFY="/Applications/Spotify.app"
LLS="${APPS:-/Applications}/Local Lyrics.app"
note() { node "$HERE/smoke.mjs" note --phase "${SMOKE_PHASE:-spotify}" --check "$1" --ok "$2" --detail "${3:-}" >/dev/null; echo "$( [ "$2" = true ] && echo ok || { [ "$2" = false ] && echo FAIL || echo skip; })  $1 ${3:+— $3}"; }
running() { pgrep -x Spotify >/dev/null; }

case "${1:-}" in
  install)
    tmp="$(mktemp -d)"
    dmg="Spotify.dmg"; [ "$(uname -m)" = arm64 ] && dmg="SpotifyARM64.dmg"
    curl -fsSL --retry 3 -o "$tmp/Spotify.dmg" "https://download.scdn.co/$dmg" || { note "download Spotify ($dmg)" false; exit 1; }
    hdiutil attach -nobrowse -readonly -mountpoint "$tmp/mnt" "$tmp/Spotify.dmg" >/dev/null || { note "open Spotify's dmg" false; exit 1; }
    src="$(find "$tmp/mnt" -maxdepth 2 -name Spotify.app | head -1)"
    [ -n "$src" ] || { note "dmg has Spotify.app" false "$(ls "$tmp/mnt")"; hdiutil detach "$tmp/mnt" -quiet; exit 1; }
    rm -rf "$SPOTIFY"; ditto "$src" "$SPOTIFY"; rc=$?
    hdiutil detach "$tmp/mnt" -quiet || true
    v="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SPOTIFY/Contents/Info.plist" 2>/dev/null)"
    echo "$v" > "$OUT/spotify-version"
    note "Spotify installed into /Applications ($dmg)" "$([ $rc -eq 0 ] && [ -n "$v" ] && echo true || echo false)" "version $v; Apps: $(ls "$SPOTIFY/Contents/Resources/Apps" | tr '\n' ' ')"
    codesign --verify --deep --strict "$SPOTIFY" 2>/dev/null && note "Spotify's signature valid (as shipped)" true || note "Spotify's signature valid (as shipped)" null "codesign --verify failed"
    [ $rc -eq 0 ] && [ -n "$v" ]
    ;;
  quit)
    running || exit 0
    pkill -TERM -x Spotify; for _ in $(seq 15); do running || break; sleep 1; done
    running && { pkill -KILL -f "$SPOTIFY/Contents"; sleep 2; }
    running && { note "Spotify closed" false "still running"; exit 1; }
    true
    ;;
  launch)
    secs="${2:-20}"; label="${3:-Spotify}"; patched="${4:-}"
    bash "$0" quit
    f="$(echo "$label" | tr -c 'A-Za-z0-9\n' '-')"
    since=$(date +%s)
    "$SPOTIFY/Contents/MacOS/Spotify" --remote-debugging-port=9222 --enable-logging --log-file="$OUT/spotify-$f-cef.log" --log-severity=info \
      >"$OUT/spotify-$f-stdout.log" 2>&1 &
    pid=$!
    node "$HERE/spotify.mjs" cdp --port 9222 --wait "$secs" --label "$label" ${patched:+--patched true} || true
    # (the DevTools wait may end early: Spotify still gets its full <secs>)
    left=$(( since + secs - $(date +%s) )); [ $left -gt 0 ] && sleep $left
    alive=false; running && alive=true
    note "$label: Spotify starts and keeps running ${secs} s" "$alive" "$(pgrep -x Spotify | head -1 | sed 's/^/pid /')$(kill -0 $pid 2>/dev/null || echo " (the process started exited)")"
    crashes=()
    for d in "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports; do
      [ -d "$d" ] || continue
      while IFS= read -r c; do [ "$(stat -f %m "$c")" -ge "$since" ] && crashes+=("$c") && cp "$c" "$OUT/" 2>/dev/null; done < <(find "$d" -maxdepth 1 -iname 'Spotify*' 2>/dev/null)
    done
    note "$label: no Spotify crash report" "$([ ${#crashes[@]} -eq 0 ] && echo true || echo false)" "${crashes[*]:-}"
    bash "$0" quit
    logs=("$OUT/spotify-$f-cef.log" "$OUT/spotify-$f-stdout.log")
    for l in "$HOME/Library/Application Support/Spotify/"*.log "$HOME/Library/Logs/Spotify/"*; do [ -f "$l" ] && cp "$l" "$OUT/spotify-$f-$(basename "$l")" && logs+=("$OUT/spotify-$f-$(basename "$l")"); done
    node "$HERE/spotify.mjs" spotify-log --label "$label" "${logs[@]}" || true
    $alive && [ ${#crashes[@]} -eq 0 ]
    ;;
  tcc-allow)
    id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$LLS/Contents/Info.plist" 2>/dev/null)"
    [ -n "$id" ] || { note "App Management: allow Local Lyrics" false "no bundle id in $LLS"; exit 1; }
    sql="INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceSystemPolicyAppBundles', '$id', 0, 2, 4, 1, 0);"
    done_in=()
    sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "$sql" 2>"$OUT/tcc-user.txt" && done_in+=("user TCC.db")
    sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "$sql" 2>"$OUT/tcc-system.txt" && done_in+=("system TCC.db")
    note "App Management: allowed $id (as in System Settings)" "$([ ${#done_in[@]} -gt 0 ] && echo true || echo null)" "${done_in[*]:-could not write either TCC database: $(head -c 150 "$OUT/tcc-user.txt")}"
    [ ${#done_in[@]} -gt 0 ]
    ;;
  *)
    echo "usage: spotify-mac.sh install|launch|quit|tcc-allow" >&2; exit 2 ;;
esac
