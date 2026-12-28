#!/usr/bin/env bash
# Spotify's own page code to the PRIVATE repo (branch dump-mac or dump-win, replaced each time), so a fix can be worked
# out from it. Never to this public one: it's Spotify's.  dump.sh <Spotify folder>   Needs SOURCE and SOURCE_TOKEN.
set -euo pipefail
sp="$1"; d="$(mktemp -d)"; cd "$d"; git init -q .
if [ "$RUNNER_OS" = macOS ]; then
  name=mac; apps="$sp/Contents/Resources/Apps"; snap="$sp/Contents/Frameworks/Chromium Embedded Framework.framework/Resources"
else name=win; apps="$sp/Apps"; snap="$sp"; fi
mkdir "$name"; cp "$apps/xpui.spa" "$name/"
for f in "$snap"/v8_context_snapshot*.bin; do gzip -c "$f" > "$name/$(basename "$f").gz"; done
echo "${SPOTIFY_VERSION:-?}" > "$name/version.txt"
git add . && git -c user.name=ci -c user.email=ci@users.noreply.github.com commit -qm "Spotify ${SPOTIFY_VERSION:-?} ($name)"
git -c http.https://github.com/.extraheader="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$SOURCE_TOKEN" | base64 | tr -d '\n')" push -qf "https://github.com/$SOURCE.git" "HEAD:refs/heads/dump-$name"
echo "Spotify ${SPOTIFY_VERSION:-?} is on the private branch dump-$name"
