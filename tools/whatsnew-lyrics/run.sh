#!/bin/zsh
# Draws the lyrics' What's New film (1.8.0, again for 1.9.0) and the website's lyrics clips, offscreen: the real lyric scenes
# (Shared/Music) playing the demo verse (LyricsDemo: our own words and cover), no window, no player.
# usage: tools/whatsnew-lyrics/run.sh film  <out.mov> <dark|light>      1280×800, 30 fps, HEVC + a .jpg poster
#        tools/whatsnew-lyrics/run.sh still <outDir> <dark|light> 1.0,4.2,…   frames of the film as PNGs
#        tools/whatsnew-lyrics/run.sh clips <outDir> [style,…]          <style>.mp4 + .webp for the website
#        tools/whatsnew-lyrics/run.sh places <outDir>                   screensaver / lock / desktop stills (webp)
# LYRICS_COVER=<file.jpg> draws over that cover instead of ours, in its colours (the website's clips).
# Intermediate PNGs stay in the build folder (.dd/whatsnew-lyrics/tmp).
set -e
ROOT="${0:A:h:h:h}"
BIN="${WHATSNEW_LYRICS_BUILD:-$ROOT/.dd/whatsnew-lyrics}"
TMP="$BIN/tmp"
mkdir -p "$TMP"
APP="$BIN/whatsnew-lyrics"
if [[ ! -x "$APP" || "$ROOT/tools/whatsnew-lyrics/main.swift" -nt "$APP" || -n "$(find "$ROOT/Shared" -name '*.swift' -newer "$APP" -print -quit)" ]]; then
  xcrun -sdk macosx swiftc -O -suppress-warnings -import-objc-header "$ROOT/Shared/Bridging.h" -I "$ROOT/Shared" \
    "$ROOT"/Shared/*.swift "$ROOT"/Shared/Scenes/*.swift "$ROOT"/Shared/Music/*.swift "$ROOT"/Shared/Weather/*.swift \
    "$ROOT"/Shared/Signals/*.swift "$ROOT"/App/Music/*.swift "$ROOT"/tools/whatsnew-lyrics/main.swift -o "$APP"
fi
export DOTSTUDIO_FONTS="$ROOT/App/Fonts"
MODE=$1 OUT=$2
case $MODE in
film)
  "$APP" film "$3" | ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s 1280x800 -r 30 -i - -an \
    -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p10le" -c:v libx265 -crf 21 -preset slow -tag:v hvc1 \
    -color_primaries bt709 -color_trc bt709 -colorspace bt709 -x265-params log-level=error -movflags +faststart "$OUT"
  "$APP" poster "$3" "$TMP/poster-$3.png"
  ffmpeg -v error -y -i "$TMP/poster-$3.png" -q:v 3 "${OUT%.mov}.jpg" ;;
still) mkdir -p "$OUT"; "$APP" still "$3" "$OUT" "$4" ;;
places)
  mkdir -p "$OUT"; "$APP" places "$TMP"
  for n in screensaver lock-screen desktop; do cwebp -quiet -q 84 "$TMP/$n.png" -o "$OUT/$n.webp"; done ;;
clips)
  mkdir -p "$OUT"
  print -l ${(s:,:)${3:-$("$APP" styles)}} | xargs -P 4 -I{} "$0" clip "$OUT" {} ;;
clip)     # one of them
  "$APP" clip "$3" | ffmpeg -v error -y -f rawvideo -pix_fmt bgra -s 1280x800 -r 30 -i - -an \
    -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" -c:v libx264 -profile:v high -crf 27 -preset slow -g 60 \
    -color_primaries bt709 -color_trc bt709 -colorspace bt709 -movflags +faststart "$OUT/$3.mp4"
  "$APP" clipposter "$3" "$TMP/$3.png"
  cwebp -quiet -q 80 "$TMP/$3.png" -o "$OUT/$3.webp" ;;
*) sed -n 2,11p "$0"; exit 2 ;;
esac
