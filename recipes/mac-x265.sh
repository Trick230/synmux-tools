#!/bin/bash
# x265 with 8, 10 and 12 bits, for the Mac.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mac-parts.sh"
x265_build "$SRC"
cp 8/x265 "$OUT/x265"
seal "$OUT/x265"
