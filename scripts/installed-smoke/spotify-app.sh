#!/usr/bin/env bash
# install / launch / quit / … the real Spotify on this computer: spotify-mac.sh on a Mac, spotify-windows.ps1 on Windows.
HERE="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)" in
  Darwin) exec bash "$HERE/spotify-mac.sh" "$@" ;;
  MINGW*|MSYS*|CYGWIN*) exec pwsh -NoProfile -NonInteractive -File "$(cygpath -w "$HERE/spotify-windows.ps1")" "$@" ;;
  *) echo "The real-Spotify test runs on a Mac or Windows (this is $(uname -s)); spotify-local.sh runs the API half anywhere." >&2; exit 2 ;;
esac
