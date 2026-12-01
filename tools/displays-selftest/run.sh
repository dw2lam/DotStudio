#!/bin/zsh
# Headless checks of display setups (Shared/DisplaySetup.swift, issue #7): matching a set of
# displays, making a new setup from the one it grew out of, the one-time migration of the old
# per-display pins, displays back under a new UUID (matched by name) and identical monitors'
# "#2" keys, state changes (default / custom / spanned), the pin mirror both ways, the saver's
# style resolution, the cap, and the MCP keys (display.<key>.<field>). Pure: no displays, no
# files outside a temp dir.
# usage: tools/displays-selftest/run.sh      (exit status 0 = all checks passed)
set -e
ROOT="${0:A:h:h:h}"
BIN="${DISPLAYS_SELFTEST_BUILD:-$ROOT/.dd/displays-selftest}"
mkdir -p "$BIN"
xcrun -sdk macosx swiftc -O -suppress-warnings -import-objc-header "$ROOT/Shared/Bridging.h" -I "$ROOT/Shared" \
  "$ROOT"/Shared/*.swift "$ROOT"/Shared/Scenes/*.swift "$ROOT"/Shared/Music/*.swift "$ROOT"/Shared/Weather/*.swift \
  "$ROOT"/Shared/Signals/*.swift "$ROOT"/Shared/Signals/Fetch/*.swift "$ROOT"/Shared/AI/*.swift \
  "$ROOT/tools/displays-selftest/main.swift" -o "$BIN/displays-selftest"
TMP="$(mktemp -d)"
DOTSTUDIO_STORE_DIR="$TMP/store" "$BIN/displays-selftest"
rm -rf "$TMP"
