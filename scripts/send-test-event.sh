#!/bin/zsh
# Feed a fake Claude Code / Codex hook payload through the real hook bridge to a running Rail.
#   scripts/send-test-event.sh <claude|codex> <SessionStart|UserPromptSubmit|Stop|SessionEnd|PermissionRequest> [session-id] [cwd]
# Default: the debug build's hook with `--channel dev`, so events reach only a Rail started with `swift run`
# (SwitchStationDev), never the installed Rail. `RAIL_TEST_CHANNEL=stable` uses the bundled hook in dist/ and the
# stable Rail's socket. The payloads carry fake prompt / response text that must never show up anywhere.
set -euo pipefail
cd "$(dirname "$0")/.."
PROVIDER="${1:?provider}"; EVENT="${2:?event}"; SID="${3:-test-session-1}"; CWD="${4:-$PWD}"
if [[ "${RAIL_TEST_CHANNEL:-dev}" == "stable" ]]; then
  HOOK="dist/SwitchStation Rail.app/Contents/MacOS/SwitchStationHook"; CHANNEL=()
  [[ -x "$HOOK" ]] || { echo "no bundled hook: run scripts/bundle.sh first" >&2; exit 66; }
else
  HOOK="$(swift build --show-bin-path)/SwitchStationHook"; CHANNEL=(--channel dev)
  [[ -x "$HOOK" ]] || { echo "no debug hook: run swift build first" >&2; exit 66; }
fi
PAYLOAD="scripts/fake-hook-payloads/$EVENT.json"
[[ -f "$PAYLOAD" ]] || { echo "unknown event $EVENT" >&2; exit 64; }
OUT="$(sed -e "s|__SID__|$SID|" -e "s|__CWD__|$CWD|" "$PAYLOAD" | "$HOOK" --provider "$PROVIDER" "${CHANNEL[@]}")"
RC=$?
[[ -z "$OUT" ]] || { echo "FAIL: hook printed to stdout: $OUT" >&2; exit 1; }
echo "$PROVIDER $EVENT $SID → hook exit $RC, stdout empty"
