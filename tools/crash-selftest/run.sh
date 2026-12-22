#!/bin/zsh
# The crash reporter's self-test: crashes a DEBUG build of the app on purpose (in a child
# process, against a throwaway store) and checks what the next launch finds — the crash
# marker, the signal, the exception's reason, the breadcrumbs, the matching macOS .ips
# report, the GitHub issue URL's length, and safe mode after two quick crashes.
#
# Crashing makes macOS write a real crash report and may show its "quit unexpectedly"
# dialog, so run it in a VM / test account, never on a Mac someone is using:
#   tools/crash-selftest/run.sh [path/to/Debug/DotStudio.app]     (exit status 0 = all passed)
# The first part crashes nothing (it leaves the marker of a made-up crash) and is safe anywhere:
#   tools/crash-selftest/run.sh --no-crash [path/to/Debug/DotStudio.app]
set -u
ROOT="${0:A:h:h:h}"
NO_CRASH=0
[[ "${1:-}" == --no-crash ]] && { NO_CRASH=1; shift }
APP="${1:-$ROOT/build/dd/Build/Products/Debug/DotStudio.app}"
BIN="$APP/Contents/MacOS/DotStudio"
[[ -x "$BIN" ]] || { echo "no app at $APP (build Debug first)"; exit 2; }
fails=0
check() {   # check <label> <file> <pattern>
  if grep -qE "$3" "$2"; then echo "  ok   $1"; else echo "  FAIL $1 (no /$3/ in $2)"; cat "$2"; fails=$((fails + 1)); fi
}
selftest() {   # selftest <store> <out>  → what the next launch found
  DOTSTUDIO_STORE_DIR="$1" DOTSTUDIO_CRASH_SELFTEST="$2" "$BIN" > "$2.txt" 2>/dev/null
}
crash() {   # crash <store> <kind>  → exit status of the crashing child
  DOTSTUDIO_STORE_DIR="$1" DOTSTUDIO_DEBUG_CRASH="$2" "$BIN" >/dev/null 2>&1
  echo $?
}

finish() {
  echo
  if [[ $fails -eq 0 ]]; then echo "crash self-test: PASS"; else echo "crash self-test: $fails FAILED"; fi
  exit $(( fails > 0 ))
}

echo "== what the issue link and the clipboard carry (a made-up crash)"
T="$(mktemp -d)"
mkdir -p "$T/Logs" "$T/diag"
echo "signal 6 time $(date +%s)" > "$T/Logs/crash.marker"
echo "NSGenericException: SECRET-reason" > "$T/Logs/exception.txt"
echo "10:00:00.000  select “SECRET-preset” [scene aurora]" > "$T/Logs/breadcrumbs.txt"
{ echo '{"app_name":"DotStudio"}'; repeat 3000 echo '{"image":"SECRET-library-0123456789"}'; } > "$T/diag/DotStudio-test.ips"
DOTSTUDIO_DIAG_REPORTS_DIR="$T/diag" selftest "$T" "$T/out"
check "crash found" "$T/out.txt" "^summary: NSGenericException: SECRET-reason"
check "macOS crash report matched" "$T/out.txt" "^ips: DotStudio-test.ips"
check "issue link: title and instructions" "$T/out/issue-url.txt" "^https://github.com/dw2lam/DotStudio/issues/new\?title=Crash%20report&body="
if grep -qiE "SECRET|select|NSGeneric|SIG|macOS|Mac[0-9]" "$T/out/issue-url.txt"; then
  echo "  FAIL issue link carries report details"; cat "$T/out/issue-url.txt"; fails=$((fails + 1))
else echo "  ok   issue link carries nothing from the report"; fi
check "clipboard: the last actions" "$T/out/paste.txt" "SECRET-preset"
check "clipboard: a long report is cut, and says so" "$T/out/paste.txt" "cut to fit"
check "clipboard fits in an issue" "$T/out.txt" "^pasteLength: [1-5]?[0-9]{4}$|^pasteLength: 60000$"
[[ $NO_CRASH -eq 1 ]] && finish

for kind in segv abort trap exception; do
  echo "== $kind"
  T="$(mktemp -d)"
  st=$(crash "$T" "$kind")
  [[ $st -ge 128 ]] && echo "  ok   child died by signal $((st - 128))" || { echo "  FAIL child exit $st"; fails=$((fails + 1)); }
  sleep 3   # ReportCrash writes the .ips a moment later
  selftest "$T" "$T/out"
  check "crash found on next launch" "$T/out.txt" "^pending: yes"
  check "breadcrumbs kept" "$T/out.txt" "^lastBreadcrumb: .*debug crash: $kind"
  case $kind in
    segv) check "signal named" "$T/out.txt" "SIGSEGV|SIGBUS" ;;
    abort) check "signal named" "$T/out.txt" "SIGABRT" ;;
    trap) check "signal named" "$T/out.txt" "SIGTRAP" ;;
    exception) check "exception reason recorded" "$T/out.txt" "^summary: NSGenericException: The window has been marked" ;;
  esac
  check "issue URL within limits" "$T/out.txt" "^issueURLLength: [0-9]{2,4}$"
  check "report written" "$T/out/report.txt" "Last actions"
  grep -E "^ips:" "$T/out.txt" | sed 's/^/  info /'
  selftest "$T" "$T/again"
  check "offered only once" "$T/again.txt" "^pending: no"
done

echo "== safe mode (two crashes within 60 s of launch)"
T="$(mktemp -d)"
crash "$T" abort >/dev/null
crash "$T" abort >/dev/null
selftest "$T" "$T/out"
check "safe mode on" "$T/out.txt" "^safeMode: true"
selftest "$T" "$T/after"
check "a clean launch after it: safe mode off" "$T/after.txt" "^safeMode: false"

finish
