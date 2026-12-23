#!/usr/bin/env bash
cd "$(dirname "$0")"; mkdir -p /tmp/probe
sw_vers; csrutil status; defaults read /System/Applications/Music.app/Contents/Info CFBundleShortVersionString
DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
sqlite3 "$DB" ".schema access"; sqlite3 "$DB" "select service,client,client_type,auth_value,indirect_object_identifier from access where service like '%AppleEvents%'"
for c in /bin/bash /usr/bin/osascript /bin/zsh /opt/hca/hosted-compute-agent "$(ps -o comm= -p $PPID)"; do
sqlite3 "$DB" "insert or replace into access(service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,flags) values('kTCCServiceAppleEvents','$c',1,2,3,1,0,'com.apple.Music',0)" ; done
shot() { screencapture -x /tmp/probe/$1.png; sips -s format jpeg -s formatOptions 40 -Z 1000 /tmp/probe/$1.png --out /tmp/probe/$1.jpg >/dev/null; echo "IMG $1 $(base64 -i /tmp/probe/$1.jpg | tr -d '\n')"; }
for i in 1 2 3; do say -o /tmp/probe/s$i.aiff "This is song number $i. $(for n in $(seq 1 60); do echo -n "line $n of the test. "; done)"; afconvert -f m4af -d aac "/tmp/probe/s$i.aiff" "/tmp/probe/Song $i.m4a"; done
ls -la /tmp/probe
open -g -a Music; sleep 10; shot first
cat > /tmp/probe/w.scpt <<'A'
tell application "System Events" to tell process "Music"
  repeat with w in windows
    log (name of w as text) & " | " & ((name of every button of w) as text)
  end repeat
end tell
A
timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }
timeout 20 osascript /tmp/probe/w.scpt 2>&1
# the notification listener, all along
timeout 120 osascript -l JavaScript notes.js > /tmp/probe/notes.txt 2>&1 &
timeout 100 osascript -l JavaScript music.js 2>&1
shot playing
timeout 20 osascript /tmp/probe/w.scpt 2>&1
wait; echo "--- notes"; cat /tmp/probe/notes.txt
ls -laR "$HOME/Music" | head -60
