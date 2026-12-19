#!/usr/bin/env bash
# install / start / alive / quit / … the installed app on this computer: mac.sh on a Mac, windows.ps1 on Windows.
HERE="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)" in
  Darwin) exec bash "$HERE/mac.sh" "$@" ;;
  MINGW*|MSYS*|CYGWIN*) exec pwsh -NoProfile -NonInteractive -File "$(cygpath -w "$HERE/windows.ps1")" "$@" ;;
  *) echo "The installed-app test runs on a Mac or Windows (this is $(uname -s)); smoke.mjs alone runs anywhere." >&2; exit 2 ;;
esac
