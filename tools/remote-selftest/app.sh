#!/bin/zsh
# DotStudio's remote inside the app (App/Remote/RemoteSelfTest.swift): every op over the socket against
# the menu's own item, on a real library in a throwaway store. Headless; needs a Debug build and
# macOS 15. Run twice on the same store, to see that the stills' stamps outlive a launch. First, the
# start of a launch that NotchTune's hold carries over to, before there is an NSApplication.
#   tools/remote-selftest/app.sh [path/to/DotStudio.app]     (exit status 0 = all checks passed)
set -u
ROOT="${0:A:h:h:h}"
APP="${1:-$ROOT/.dd/remote/Build/Products/Debug/DotStudio.app}"
BIN="$APP/Contents/MacOS/DotStudio"
[[ -x "$BIN" ]] || { echo "no app at $APP"; exit 2; }
# A build without the test in it (Release) would just open DotStudio.
LC_ALL=C grep -aq RemoteSelfTestRun "$APP"/Contents/MacOS/DotStudio* || { echo "not a Debug build: $APP"; exit 2; }
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/store" "$TMP/home"
run() {
  env DOTSTUDIO_REMOTE_SELFTEST=1 DOTSTUDIO_STORE_DIR="$TMP/store" CFFIXED_USER_HOME="$TMP/home" "$BIN" > "$TMP/$1.log" 2>"$TMP/$1.err"
}
mkdir -p "$TMP/launch"
env DOTSTUDIO_REMOTE_SELFTEST=launch DOTSTUDIO_STORE_DIR="$TMP/launch" CFFIXED_USER_HOME="$TMP/home" "$BIN" > "$TMP/launch.log" 2>"$TMP/launch.err"
launch=$?
cat "$TMP/launch.log"
[[ $launch -eq 0 ]] || { echo "  FAIL the launch (exit $launch)"; tail -5 "$TMP/launch.err"; exit 1; }
run first; first=$?
grep -v '^stamps ' "$TMP/first.log"
[[ $first -eq 0 ]] || { tail -5 "$TMP/first.err"; exit $first; }
run second || { grep FAIL "$TMP/second.log"; exit 1; }
if [[ -n "$(grep '^stamps ' "$TMP/first.log")" && "$(grep '^stamps ' "$TMP/first.log")" == "$(grep '^stamps ' "$TMP/second.log")" ]]; then
  echo "  ok   the stamps are the same after a relaunch"
else
  echo "  FAIL the stamps are the same after a relaunch"; exit 1
fi
