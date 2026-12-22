#!/usr/bin/env bash
# What macOS shows when an app wants to change another app (App Management), on a clean Mac.
mkdir -p /tmp/probe; cd "$(dirname "$0")"
sw_vers; csrutil status
T=/System/Library/PrivateFrameworks/TCC.framework/Resources
ls $T | head -60
for f in $T/Localizable.loctable $T/en.lproj/Localizable.strings; do [ -f $f ] && plutil -convert json -o - $f | python3 -c '
import json,sys
d=json.load(sys.stdin); d=d.get("en",d)
for k,v in d.items():
  if "AppBundles" in k or "AppData" in k: print(k,"=",v)'; done
mk() { a="/Applications/Probe $1.app"; mkdir -p "$a/Contents/MacOS"; swiftc -O main.swift -o "$a/Contents/MacOS/Probe" || exit 1
cat > "$a/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.probe.$1</string><key>CFBundleName</key><string>Probe $1</string><key>CFBundleExecutable</key><string>Probe</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
P
codesign -s - --force "$a"; }
rows() { sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value,auth_reason from access where client like 'app.probe%'"; sqlite3 "$HOME/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value,auth_reason from access where client like 'app.probe%'"; }
windows() { osascript -e 'tell application "System Events" to repeat with p in {"UserNotificationCenter","NotificationCenter","System Settings"}
if exists process p then
tell process p to repeat with w in windows
log (p & ": " & (name of every button of w as text) & " | " & (value of every static text of w as text))
end repeat
end if
end repeat' 2>&1 | head; }
open "/Applications/Spotify.app"; sleep 15; pkill -x Spotify; sleep 2
for m in write ask; do
  mk $m; echo "== $m"; open "/Applications/Probe $m.app" --args $m $m; sleep 7
  screencapture -x /tmp/probe/$m-1.png; windows; rows; sleep 8; screencapture -x /tmp/probe/$m-2.png; cat /tmp/probe/$m.txt
  pkill -x UserNotificationCenter; sleep 1
done
echo "== allowed while it runs"
for m in write ask; do sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version, flags) VALUES ('kTCCServiceSystemPolicyAppBundles','app.probe.$m',0,2,4,1,0);"; done
sleep 8; cat /tmp/probe/write.txt; echo --; cat /tmp/probe/ask.txt
echo "== started again"; pkill -x Probe; sleep 1; for m in write ask; do open "/Applications/Probe $m.app" --args $m $m-again; done; sleep 16; cat /tmp/probe/*-again.txt
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"; sleep 8; screencapture -x /tmp/probe/settings.png
