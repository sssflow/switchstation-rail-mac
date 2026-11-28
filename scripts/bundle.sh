#!/bin/zsh
# Build dist/SwitchStation Rail.app from the Swift package (app + hook bridge inside one bundle).
#
#   scripts/bundle.sh [app] [release|debug]
#
# Release by default: a debug build writes full folder paths to its log.
# The bundle is a stable build (see SwitchStationChannel below); `swift build` / `swift run` stay on the
# development channel, with their own data folder, sockets and hook entries.
#
# Signing: set RAIL_SIGN_IDENTITY to a code-signing identity in your keychain (a self-signed certificate is
# enough) to keep the Accessibility permission across rebuilds. Without one the bundle is ad-hoc signed and
# macOS asks for Accessibility again after every rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."

MODE="${1:-app}"
CONFIG="${2:-release}"
[[ "$MODE" == "app" ]] || { echo "usage: $0 [app] [release|debug]" >&2; exit 64; }
[[ "$CONFIG" == "release" || "$CONFIG" == "debug" ]] || { echo "usage: $0 [app] [release|debug]" >&2; exit 64; }

APP_NAME="SwitchStation Rail"; MAIN_EXE="SwitchStationRail"; HOOK_EXE="SwitchStationHook"; PLIST="Resources/Info.plist"

swift build -c "$CONFIG" --product "$MAIN_EXE"
swift build -c "$CONFIG" --product "$HOOK_EXE"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

APP="dist/$APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$PLIST" "$APP/Contents/Info.plist"
cp "$BIN/$MAIN_EXE" "$APP/Contents/MacOS/$MAIN_EXE"
cp "$BIN/$HOOK_EXE" "$APP/Contents/MacOS/$HOOK_EXE"
# Stable channel: the data folder (~/Library/Application Support/SwitchStation), sockets, hook entries,
# preferences and log of an installed Rail. Written only into the bundle, never into Resources/Info.plist, so
# `swift run` and every other build stay on the development channel (SwitchStationDev).
plutil -insert SwitchStationChannel -string stable "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# App icon, menu bar icon, family icon (trademarks: see TRADEMARKS.md), when present.
for asset in AppIcon.icns MenuBarIcon.png MenuBarIcon@2x.png FamilyRemote.png; do
  [[ -f "Resources/$asset" ]] && cp "Resources/$asset" "$APP/Contents/Resources/$asset"
done
# A tree made by the exporter carries OSS_SOURCE.json (the source commits); Settings > About shows it.
if [[ -f OSS_SOURCE.json ]]; then cp OSS_SOURCE.json "$APP/Contents/Resources/OSS_SOURCE.json"; fi

# RAIL_SIGN_IDENTITY (AR_SIGN_IDENTITY is the older name), else the maintainers' local self-signed identity
# when this keychain has it, else ad-hoc. A self-signed certificate is not trusted by the system, so it does not
# show under `security find-identity -v`; it still signs and gives a stable designated requirement.
IDENTITY="${RAIL_SIGN_IDENTITY:-${AR_SIGN_IDENTITY:-SSS-Attention-Rail-Dev}}"
if security find-identity -p codesigning 2>/dev/null | grep -qF "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP/Contents/MacOS/$HOOK_EXE"
  codesign --force --sign "$IDENTITY" "$APP"
  echo "signed with: $IDENTITY"
else
  codesign --force --sign - "$APP/Contents/MacOS/$HOOK_EXE"
  codesign --force --sign - "$APP"
  echo "note: ad-hoc signed (no identity \"$IDENTITY\" in the keychain); macOS asks for Accessibility again after each rebuild" >&2
fi
echo "bundled: $APP"
