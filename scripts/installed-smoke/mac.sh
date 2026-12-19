#!/usr/bin/env bash
# The Mac half of the installed-app smoke test: install, start, check, quit the real Local Lyrics.app, the way a
# person does (unzip, drag into Applications, `xattr -cr` as the README says, open it). smoke.mjs does the rest.
#
#   mac.sh install <zip> <version>   put the app from the zip into /Applications (replacing one that's there)
#   mac.sh start                     open it (like a double-click) and wait for its process
#   mac.sh alive <label>             still running, no crash report
#   mac.sh quit <label>              quit it like Cmd+Q (an Apple Event), then SIGTERM, then (a failure) SIGKILL
#   mac.sh agents                    the launch agents it adds start this copy
#   mac.sh screenshot <name>         the screen, for the artifacts
#
# Env: SMOKE_OUT (results, as smoke.mjs), SMOKE_PHASE (the phase shown in the table), APPS (default /Applications).
set -o pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${SMOKE_OUT:-$PWD/smoke-out}"
mkdir -p "$OUT"
APPS="${APPS:-/Applications}"
APP="$APPS/Local Lyrics.app"
PROC="Local Lyrics" # the main process (helpers are "Local Lyrics Helper (…)")
note() { node "$HERE/smoke.mjs" note --phase "${SMOKE_PHASE:-mac}" --check "$1" --ok "$2" --detail "${3:-}" >/dev/null; echo "$( [ "$2" = true ] && echo ok || { [ "$2" = false ] && echo FAIL || echo skip; })  $1 ${3:+— $3}"; }
pid() { pgrep -x "$PROC" | head -1; }

case "${1:-}" in
  install)
    zip="$2"; want="$3"
    # an app that's running is quit first (the person would quit it before replacing it)
    [ -n "$(pid)" ] && bash "$0" quit "before install"
    tmp="$(mktemp -d)"
    ditto -x -k "$zip" "$tmp" || { note "unzip" false "$zip"; exit 1; }
    [ -d "$tmp/Local Lyrics.app" ] || { note "zip has Local Lyrics.app" false "$(ls "$tmp")"; exit 1; }
    had=false; [ -d "$APP" ] && had=true
    rm -rf "$APP" && mv "$tmp/Local Lyrics.app" "$APP" || { note "copied into $APPS" false; exit 1; }
    xattr -cr "$APP" 2>/dev/null || true
    got="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null)"
    note "installed into $APPS$($had && echo ' (replacing the old one)')" "$([ "$got" = "$want" ] && echo true || echo false)" "version $got (expected $want)"
    if codesign --verify --deep --strict "$APP" 2>"$OUT/codesign.txt"; then note "code signature valid" true "$(codesign -dv "$APP" 2>&1 | grep -E '^(Authority|Signature)=' | head -1)"
    else note "code signature valid" false "$(head -c 200 "$OUT/codesign.txt")"; fi
    [ "$got" = "$want" ]
    ;;
  start)
    date +%s > "$OUT/started-at"
    open "$APP" || { note "open the app" false; exit 1; }
    for _ in $(seq 60); do [ -n "$(pid)" ] && break; sleep 1; done
    p="$(pid)"
    note "app process started" "$([ -n "$p" ] && echo true || echo false)" "pid ${p:-none}"
    [ -n "$p" ]
    ;;
  alive)
    p="$(pid)"
    note "still running (${2:-})" "$([ -n "$p" ] && echo true || echo false)" "pid ${p:-gone}"
    since="$(cat "$OUT/started-at" 2>/dev/null || echo 0)"
    crashes=()
    for d in "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports; do
      [ -d "$d" ] || continue
      while IFS= read -r f; do
        [ "$(stat -f %m "$f")" -ge "$since" ] && crashes+=("$f") && cp "$f" "$OUT/" 2>/dev/null
      done < <(find "$d" -maxdepth 1 -name 'Local Lyrics*' 2>/dev/null)
    done
    note "no crash reports (${2:-})" "$([ ${#crashes[@]} -eq 0 ] && echo true || echo false)" "${crashes[*]:-}"
    [ -n "$p" ] && [ ${#crashes[@]} -eq 0 ]
    ;;
  quit)
    p="$(pid)"
    if [ -z "$p" ]; then note "quit (${2:-})" false "wasn't running"; exit 1; fi
    how=""
    # Cmd+Q / the menu bar's Quit: an Apple Event (in the background: it can wait on a permission prompt)
    osascript -e 'tell application "Local Lyrics" to quit' >/dev/null 2>&1 &
    for _ in $(seq 20); do kill -0 "$p" 2>/dev/null || { how="quit (Apple Event)"; break; }; sleep 1; done
    # what logging out / an update does: SIGTERM (the app quits normally on it)
    if [ -z "$how" ]; then
      kill -TERM "$p" 2>/dev/null
      for _ in $(seq 20); do kill -0 "$p" 2>/dev/null || { how="quit on SIGTERM (the Apple Event didn't quit it)"; break; }; sleep 1; done
    fi
    kill %1 2>/dev/null # (osascript, if it's still waiting)
    if [ -z "$how" ]; then
      kill -KILL "$p" 2>/dev/null; sleep 2
      note "quits cleanly (${2:-})" false "didn't quit on an Apple Event or SIGTERM within 40 s: killed"
      exit 1
    fi
    sleep 2
    left="$(pgrep -f "$APP/Contents" | tr '\n' ' ')"
    [ -n "$left" ] && { pkill -KILL -f "$APP/Contents"; note "no helper processes left (${2:-})" false "pids $left"; }
    note "quits cleanly (${2:-})" true "$how"
    ;;
  agents)
    # what the app adds to macOS by itself: open at login, and the update check while it's closed. Both start this app.
    for a in app.locallyrics.studio app.locallyrics.studio.update; do
      f="$HOME/Library/LaunchAgents/$a.plist"
      if [ -f "$f" ]; then
        grep -q "<string>$APP/Contents/MacOS/" "$f" && note "launch agent $a starts this app" true || note "launch agent $a starts this app" false "$(grep -o '<string>/[^<]*' "$f" | head -1)"
      else note "launch agent $a" null "not there"; fi
    done
    ;;
  screenshot)
    screencapture -x "$OUT/${2:-screen}.png" 2>/dev/null || echo "(no screenshot)"
    ;;
  *)
    echo "usage: mac.sh install|start|alive|quit|screenshot" >&2; exit 2 ;;
esac
