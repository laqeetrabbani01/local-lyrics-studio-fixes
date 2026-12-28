#!/usr/bin/env bash
# Which build everyone has: the version in updates/app.signed.json, and the private build-N and commit it was made from.
# Prints version=, build= and commit= lines (for $GITHUB_OUTPUT). Needs GH_TOKEN (SOURCE_TOKEN) and SOURCE.
set -euo pipefail
version=$(node -p 'JSON.parse(JSON.parse(require("fs").readFileSync("updates/app.signed.json", "utf8")).payload).version')
line=$(gh api "repos/$SOURCE/releases?per_page=100" -q ".[] | select(any(.assets[]; .name == \"Local-Lyrics-$version-mac-arm64.zip\")) | select(.tag_name | startswith(\"build-\")) | .tag_name + \" \" + .target_commitish" | head -1)
[ -n "$line" ] || { echo "::error::No private build-N holds $version" >&2; exit 1; }
echo "version=$version"
echo "build=${line% *}"
echo "commit=${line#* }"
