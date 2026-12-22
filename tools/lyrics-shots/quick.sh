#!/bin/zsh
# run.sh, but compiled from the lyrics scenes alone (seconds instead of a minute and a half): for
# working on a style. Same options. RGBA and MusicGeometry are cut out of the app's own files.
set -e
ROOT="${0:A:h:h:h}"
BIN="${LYRICS_SHOTS_BUILD:-$ROOT/.dd/lyrics-shots-quick}"
mkdir -p "$BIN"
SRC=("$ROOT"/Shared/Music/LyricScene.swift "$ROOT"/Shared/Music/LyricsScene*.swift "$ROOT"/Shared/Music/{MissingCover,LyricsDemo,LyricsFeel,LyricsIcons,LyricsSpec,LyricsTitle,LyricsTrack}.swift
     "$ROOT"/tools/lyrics-shots/*.swift)
if [[ ! -x "$BIN/lyrics-shots" || -n "$(find $SRC -newer "$BIN/lyrics-shots" -print -quit)" ]]; then
  { echo "import AppKit"; echo "import simd"
    awk '/^struct RGBA/ {on=1} on {print} on && /^}/ {exit}' "$ROOT/Shared/Preset.swift"
    # MusicGeometry without the parts that need the music settings
awk '/^enum MusicGeometry/ {on=1} on && /enum Card \{/ {skip=1} on && /func stageBlock/ {print "}"; exit} on && !skip {print} skip && /^    }/ {skip=0}' "$ROOT/Shared/Music/MusicScene.swift"
  } > "$BIN/stub.swift"
  xcrun -sdk macosx swiftc -O -wmo -num-threads 6 $SRC "$BIN/stub.swift" -o "$BIN/lyrics-shots"
fi
"$BIN/lyrics-shots" "$@"
