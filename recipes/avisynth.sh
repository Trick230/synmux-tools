#!/bin/bash
# AviSynth+: the library alone, as ffmpeg loads it.
set -euo pipefail
apt-get -qq update && apt-get -qq install -y --no-install-recommends git g++ cmake ninja-build > /dev/null
git config --global --add safe.directory '*'
cmake -S /src -B /build -G Ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_PLUGINS=OFF
ninja -C /build
strip --strip-unneeded -o /out/libavisynth.so "$(find /build -name 'libavisynth.so.*' -type f)"
