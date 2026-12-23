#!/bin/zsh
# Headless checks of the app's lyrics windows (App/LyricsWindows.swift): the policy (which windows,
# in which mode, awake or not), their geometry, the menu's edits, the windows' setup and a whole
# session — play, pause, lock, screensaver, sleep, quit — driven through the real controller with
# the session told to it. No window is ever ordered in, no lock-screen space is made (its private
# symbols are only looked up), nothing is locked, no player is read. Prints what a frame costs.
# usage: tools/lyrics-windows-selftest/run.sh      (exit status 0 = all checks passed)
set -e
ROOT="${0:A:h:h:h}"
BIN="${LYRICS_WINDOWS_SELFTEST_BUILD:-$ROOT/.dd/lyrics-windows-selftest}"
mkdir -p "$BIN"
xcrun -sdk macosx swiftc -O -suppress-warnings -import-objc-header "$ROOT/Shared/Bridging.h" -I "$ROOT/Shared" \
  "$ROOT"/Shared/*.swift "$ROOT"/Shared/Scenes/*.swift "$ROOT"/Shared/Music/*.swift "$ROOT"/Shared/Weather/*.swift \
  "$ROOT"/Shared/Signals/*.swift "$ROOT"/Shared/Signals/Fetch/*.swift \
  "$ROOT/Shared/AI/LibraryEdits.swift" "$ROOT/Shared/AI/LibraryOps.swift" "$ROOT/Shared/AI/AIBridge.swift" "$ROOT/Shared/AI/UnixSocket.swift" "$ROOT/Shared/AI/AIStore.swift" \
  "$ROOT"/App/Wallpaper{Settings,Pick,Power,Pacing,Budget,Activity}.swift "$ROOT/App/MusicFeedHub.swift" "$ROOT/App/LyricsWindows.swift" \
  "$ROOT/App/LyricsWindowsPolicy.swift" "$ROOT/App/LyricsWindow.swift" "$ROOT/App/LockScreenSpace.swift" \
  "$ROOT/tools/lyrics-windows-selftest/main.swift" -o "$BIN/lyrics-windows-selftest"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/store" "$TMP/home"
env -u DOTSTUDIO_MUSIC_FAKE DOTSTUDIO_STORE_DIR="$TMP/store" CFFIXED_USER_HOME="$TMP/home" "$BIN/lyrics-windows-selftest"
