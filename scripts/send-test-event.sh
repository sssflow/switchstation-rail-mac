#!/bin/zsh
# Feed a fake Claude Code / Codex hook payload through the real hook bridge to a running Rail.
#   scripts/send-test-event.sh <claude|codex> <SessionStart|UserPromptSubmit|Stop|SessionEnd|PermissionRequest> [session-id] [cwd]
# Uses the bundled hook (dist/, the stable Rail's socket) if present, else the debug build with `--channel dev`
# (the socket of a Rail started with `swift run`, in SwitchStationDev). The payloads carry fake prompt / response
# text that must never show up anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."
PROVIDER="${1:?provider}"; EVENT="${2:?event}"; SID="${3:-test-session-1}"; CWD="${4:-$PWD}"
HOOK="dist/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook"
CHANNEL=()
[[ -x "$HOOK" ]] || { HOOK="$(swift build --show-bin-path)/SwitchStationHook"; CHANNEL=(--channel dev); }
PAYLOAD="scripts/fake-hook-payloads/$EVENT.json"
[[ -f "$PAYLOAD" ]] || { echo "unknown event $EVENT" >&2; exit 64; }
OUT="$(sed -e "s|__SID__|$SID|" -e "s|__CWD__|$CWD|" "$PAYLOAD" | "$HOOK" --provider "$PROVIDER" "${CHANNEL[@]}")"
RC=$?
[[ -z "$OUT" ]] || { echo "FAIL: hook printed to stdout: $OUT" >&2; exit 1; }
echo "$PROVIDER $EVENT $SID → hook exit $RC, stdout empty"
