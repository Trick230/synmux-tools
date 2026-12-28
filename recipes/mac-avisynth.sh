#!/bin/bash
# AviSynth+ for the Mac: the library alone, as ffmpeg loads it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mac-parts.sh"
cmake -S "$SRC" -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_PLUGINS=OFF "$apart"
ninja -C build
cp "$(find build -name 'libavisynth*.dylib' -type f)" "$OUT/libavisynth.dylib"
# a library keeps the names it gives to others
seal "$OUT/libavisynth.dylib" -x
