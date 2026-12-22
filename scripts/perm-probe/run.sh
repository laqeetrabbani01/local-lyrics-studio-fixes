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
shot() { screencapture -x /tmp/probe/$1.png; sips -s format jpeg -s formatOptions 45 -Z 1100 /tmp/probe/$1.png --out /tmp/probe/$1.jpg >/dev/null; echo "IMG $1 $(base64 -i /tmp/probe/$1.jpg | tr -d '\n')"; }
mk ask; open "/Applications/Probe ask.app" --args ask ask; sleep 1; shot a1; sleep 2; shot a2; windows; rows; cat /tmp/probe/ask.txt
log show --last 1m --predicate 'process == "tccd" AND eventMessage CONTAINS "AppBundles"' --style compact | cut -c1-400 | tail -25
pkill -x Probe; sleep 1
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"; sleep 9; shot settings
osascript -e 'tell application "System Events" to tell process "System Settings" to get {position, size, name} of every window' 2>&1
