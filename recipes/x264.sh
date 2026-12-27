#!/bin/bash
# x264 with 8 and 10 bits in one program that needs no library of the system. It reads raw video only: no lavf, no scripts.
set -euo pipefail
apt-get -qq update && apt-get -qq install -y --no-install-recommends gcc make nasm libc6-dev > /dev/null
cp -r /src /build && cd /build
# some come without the right to run
chmod +x configure version.sh config.guess config.sub tools/*.sh
./configure --bit-depth=all --chroma-format=all --disable-lavf --disable-swscale --disable-ffms --disable-gpac --disable-lsmash \
    --disable-avs --disable-vpy --disable-opencl --extra-ldflags=-static
make -j"$(nproc)" x264
strip -o /out/x264 x264
