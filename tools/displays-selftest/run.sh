#!/bin/zsh
# Headless checks of display setups (Shared/DisplaySetup.swift, issues #7 and #5): matching a set
# of displays, making a new setup from the one it grew out of, the one-time migration of the old
# per-display pins, an older library's per-setup overrides moving to the per-display store, a
# display carrying its own settings to another desk, displays back under a new UUID (matched by
# name) and identical monitors' "#2" keys, how a setup plays (same / each / picture, the picture
# kept while away from it), state changes, the pin mirror both ways, the saver's style
# resolution, the caps, and the MCP keys (display.<key>.<field>, displays.mode,
# displays.remembered). Also what guards the library itself: when library.json may be written
# (SharedStore), what a shared style may bring, Undo of an assistant's change (JSONValue.undo) and
# the When editor's edits. Pure: no displays, no files outside a temp dir.
# usage: tools/displays-selftest/run.sh      (exit status 0 = all checks passed)
set -e
ROOT="${0:A:h:h:h}"
BIN="${DISPLAYS_SELFTEST_BUILD:-$ROOT/.dd/displays-selftest}"
mkdir -p "$BIN"
# The When editor's draft (App/WhenRules.swift) on its own: the rest of that file is views.
{ echo "import Foundation"; sed -n '/^struct RuleDraft/,/^}/p' "$ROOT/App/WhenRules.swift"; } > "$BIN/RuleDraft.swift"
xcrun -sdk macosx swiftc -O -suppress-warnings -import-objc-header "$ROOT/Shared/Bridging.h" -I "$ROOT/Shared" \
  "$ROOT"/Shared/*.swift "$ROOT"/Shared/Scenes/*.swift "$ROOT"/Shared/Music/*.swift "$ROOT"/Shared/Weather/*.swift \
  "$ROOT"/Shared/Signals/*.swift "$ROOT"/Shared/Signals/Fetch/*.swift "$ROOT"/Shared/AI/*.swift \
  "$BIN/RuleDraft.swift" "$ROOT/tools/displays-selftest/main.swift" -o "$BIN/displays-selftest"
TMP="$(mktemp -d)"
DOTSTUDIO_STORE_DIR="$TMP/store" CFFIXED_USER_HOME="$TMP" "$BIN/displays-selftest"
rm -rf "$TMP"
