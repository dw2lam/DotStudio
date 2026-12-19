#!/bin/zsh
# Headless checks of spanning one picture across several displays (#5): SpanGeometry's solver on
# every edge case (expected numbers), MetalRenderer.span's slices against one render of the whole
# picture (stitched vs full — scenes, photo Looks, bezel gaps, mixed densities, L-shapes, fit /
# stretch, Full Screen music's falloff), wall-clock sync across separate renderers, and the GPU
# cost of a slice vs a plain render. Offscreen only: never a real screen, sound or the user's
# library — a temp store (DOTSTUDIO_STORE_DIR) and a temp home (CFFIXED_USER_HOME).
# Writes contact sheets (full | stitched | diff ×16) to <outDir>/sheets.
# usage: tools/span-selftest/run.sh [outDir]      (exit status 0 = all checks passed)
#        SPAN_SELFTEST_ONLY=geometry|lyrics|render|time|cost … the solver (no GPU) plus just that part
set -e
ROOT="${0:A:h:h:h}"
BIN="${SPAN_SELFTEST_BUILD:-$ROOT/.dd/span-selftest}"
OUT="${1:-${TMPDIR:-/tmp}/dotstudio-span-selftest}"
mkdir -p "$BIN" "$OUT"
xcrun -sdk macosx metal -O2 -ffast-math -I "$ROOT/Shared" -o "$BIN/default.metallib" \
  "$ROOT/Shared/Shaders.metal" "$ROOT/Shared/SceneEntries.metal" "$ROOT/Shared/Weather/Weather.metal" \
  "$ROOT/Shared/SpanEntries.metal"
cp "$ROOT"/Shared/PlanetTextures/*.jpg "$BIN/" 2>/dev/null || true
rm -rf "$BIN/Engines" && cp -R "$ROOT/Shared/Engines" "$BIN/Engines"
ln -sfn "$ROOT/Shared/Films" "$BIN/Films"
rm -rf "$BIN/Photos" && mkdir -p "$BIN/Photos" && cp "$ROOT"/Shared/Photos/*.jpg "$BIN/Photos/" 2>/dev/null || true
xcrun -sdk macosx swiftc -O -suppress-warnings -import-objc-header "$ROOT/Shared/Bridging.h" -I "$ROOT/Shared" \
  "$ROOT"/Shared/*.swift "$ROOT"/Shared/Scenes/*.swift "$ROOT"/Shared/Music/*.swift "$ROOT"/Shared/Weather/*.swift \
  "$ROOT"/Shared/Signals/*.swift \
  "$ROOT/tools/span-selftest/main.swift" -o "$BIN/span-selftest"
TMP="$(mktemp -d)"
mkdir -p "$TMP/store" "$TMP/home" "$TMP/fixtures"
"$ROOT/tools/music-fixtures/make.sh" "$TMP/fixtures" >/dev/null
rc=0
DOTSTUDIO_STORE_DIR="$TMP/store" CFFIXED_USER_HOME="$TMP/home" DOTSTUDIO_MUSIC_FAKE="$TMP/fixtures/playing.json" \
  SPAN_SELFTEST_PHOTO="$ROOT/Shared/Photos/01-calahonda-cliff.jpg" "$BIN/span-selftest" "$OUT" || rc=$?
rm -rf "$TMP"
exit $rc
