#!/bin/zsh
# Copy dist/SwitchStation Rail.app (made by scripts/bundle.sh) into /Applications and open it.
# The hook entries in your Claude Code / Codex config point at the hook inside the installed app, so a fixed
# install location keeps them valid across updates.
#
#   scripts/install.sh [--dest DIR] [--no-open]
#
#   --dest DIR   install into DIR instead of /Applications (for example ~/Applications)
#   --no-open    do not open the app after installing
#
# A copy already at the destination is moved to your Trash (never deleted). If that copy is running, it is
# asked to quit first. Nothing else on your Mac is changed: hook integration is installed from the app.
set -euo pipefail
cd "$(dirname "$0")/.."

DEST_DIR="/Applications"
OPEN_AFTER=1
while (( $# )); do
  case "$1" in
    --dest) DEST_DIR="${2:?--dest needs a folder}"; shift 2 ;;
    --no-open) OPEN_AFTER=0; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "usage: $0 [--dest DIR] [--no-open]" >&2; exit 64 ;;
  esac
done

SRC="dist/SwitchStation Rail.app"
[[ -d "$SRC" ]] || { echo "build first: scripts/bundle.sh" >&2; exit 1; }
[[ -d "$DEST_DIR" ]] || { echo "no such folder: $DEST_DIR" >&2; exit 1; }
DEST_DIR="$(cd "$DEST_DIR" && pwd -P)"
DST="$DEST_DIR/SwitchStation Rail.app"
BUNDLE_ID="$(defaults read "$PWD/$SRC/Contents/Info" CFBundleIdentifier)"

# Quit the copy we are about to replace, and only that one (a Rail running from another place is left alone).
if pgrep -f "$DST/Contents/MacOS/SwitchStationRail" >/dev/null; then
  osascript -e "quit app id \"$BUNDLE_ID\"" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -f "$DST/Contents/MacOS/SwitchStationRail" >/dev/null || break; sleep 0.25; done
fi

if [[ -e "$DST" ]]; then
  TRASHED="$HOME/.Trash/SwitchStation Rail $(date +%Y%m%d-%H%M%S).app"
  mv "$DST" "$TRASHED"
  echo "previous copy moved to the Trash"
fi
ditto "$SRC" "$DST"
codesign --verify --deep "$DST"
echo "installed: $DST ($(defaults read "$DST/Contents/Info" CFBundleShortVersionString))"

if (( OPEN_AFTER )); then
  # Clean environment: opened from inside an agent session, the app would inherit that session's variables.
  env -i HOME="$HOME" USER="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin /usr/bin/open "$DST"
fi
