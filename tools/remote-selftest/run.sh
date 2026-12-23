#!/bin/zsh
# Headless checks of DotStudio's remote (App/Remote, docs/remote.md): what the two apps say to each
# other, and the server over a real socket in a temp store — hello first, welcome then state, changes
# sent once and only when something changed, ops arriving, garbage and too-long lines, an app that
# never reads, two apps, the menu let go when a connection closes or its app is killed, the socket
# file's mode, a stale one replaced, and that only NotchTune is answered. And when the menu bar item is
# away for it, and what that means for staying open (MenuHoldPolicy). No app, no window, nothing
# outside a temp dir.
# usage: tools/remote-selftest/run.sh      (exit status 0 = all checks passed)
set -e
ROOT="${0:A:h:h:h}"
BIN="${REMOTE_SELFTEST_BUILD:-$ROOT/.dd/remote-selftest}"
mkdir -p "$BIN"
xcrun -sdk macosx swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  "$ROOT/Shared/AI/UnixSocket.swift" "$ROOT"/App/Remote/Remote{Wire,Caller,Server,Hub}.swift \
  "$ROOT/App/Remote/MenuHoldPolicy.swift" \
  "$ROOT/tools/remote-selftest/main.swift" -o "$BIN/remote-selftest"
codesign --force --sign - --identifier dotstudio.remote-selftest "$BIN/remote-selftest" 2>/dev/null
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
WIRE="$(sed -n 's/^ *DotStudioRemote: *\([0-9]*\) *$/\1/p' "$ROOT/project.yml")"
DOTSTUDIO_STORE_DIR="$TMP" CFFIXED_USER_HOME="$TMP" "$BIN/remote-selftest" --info-plist "$WIRE" --docs "$ROOT/docs/remote.md"
