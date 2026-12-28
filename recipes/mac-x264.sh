#!/bin/bash
# x264 with 8 and 10 bits, for the Mac. It reads raw video only: no lavf, no scripts.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mac-parts.sh"
cp -R "$SRC" x264 && cd x264
# some come without the right to run
chmod +x configure version.sh config.guess config.sub tools/*.sh
./configure "${x264_flags[@]}"
make -j"$jobs" x264
cp x264 "$OUT/x264"
seal "$OUT/x264"
