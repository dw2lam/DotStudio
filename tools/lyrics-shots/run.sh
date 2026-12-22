#!/bin/zsh
# Draws the lyrics styles offscreen: no window, no music, no player.
# usage: tools/lyrics-shots/run.sh <outDir> [--style drift,lens|all] [--times 2,9.5,14] [--size 1600x1000]
#          [--scale 1] [--type 1.0] [--font system] [--no-icons] [--reduce-motion] [--line-timed]
#          [--track stress] every awkward case at once instead of the demo verse (70 s)
#          [--track song]   a whole invented song: verse, chorus twice, held notes, a 10 s break (84 s)
#          [--track late]   the same, 6 s later, so its title is up for a while
#          [--track end]    a word too wide for the screen as the last line, for --bounds --over-desktop
#          [--feel]         prints what LyricsFeel heard in the track, and draws nothing
#          [--bounds]       fails if any moment draws outside the safe area
#          [--artwork file.png|none] [--over-desktop]
#          [--sheet]        one contact sheet per style instead of a PNG per time
#          [--bench]        ms per frame of render(at:) + commit over the whole demo at 60 fps
#          [--draw]         ms per frame to draw it with Core Animation's Metal renderer, offscreen
#          [--check]        seeking: every frame must match the same frame drawn by a fresh scene, also after
#                           playing into a break or the end and jumping from there (--track late or song)
#          [--broken]       files no song has and sizes no screen has: none may crash a style or hold it up
#          [--displays]     two displays with a copy of the cover each: a new line may not work it out again
set -e
ROOT="${0:A:h:h:h}"
BIN="${LYRICS_SHOTS_BUILD:-$ROOT/.dd/lyrics-shots}"
mkdir -p "$BIN"
xcrun -sdk macosx swiftc -O -import-objc-header "$ROOT/Shared/Bridging.h" -I "$ROOT/Shared" \
  "$ROOT"/Shared/*.swift "$ROOT"/Shared/Scenes/*.swift "$ROOT"/Shared/Music/*.swift "$ROOT"/Shared/Weather/*.swift \
  "$ROOT"/Shared/Signals/*.swift "$ROOT"/tools/lyrics-shots/*.swift -o "$BIN/lyrics-shots"
"$BIN/lyrics-shots" "$@"
