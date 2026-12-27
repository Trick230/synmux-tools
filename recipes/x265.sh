#!/bin/bash
# x265 with 8, 10 and 12 bits in one program that needs no library of the system.
set -euo pipefail
apt-get -qq update && apt-get -qq install -y --no-install-recommends git g++ cmake ninja-build nasm > /dev/null
git config --global --add safe.directory '*'
flags=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_SHARED=OFF -DENABLE_HDR10_PLUS=ON -DENABLE_LIBNUMA=OFF)
deep=(-DHIGH_BIT_DEPTH=ON -DEXPORT_C_API=OFF -DENABLE_CLI=OFF)
mkdir -p /build/8 && cd /build
cmake -S /src/source -B 12 "${flags[@]}" "${deep[@]}" -DMAIN12=ON && ninja -C 12
cmake -S /src/source -B 10 "${flags[@]}" "${deep[@]}" && ninja -C 10
ln -s ../10/libx265.a 8/libx265_main10.a
ln -s ../12/libx265.a 8/libx265_main12.a
cmake -S /src/source -B 8 "${flags[@]}" -DLINKED_10BIT=ON -DLINKED_12BIT=ON \
    -DEXTRA_LIB="x265_main10.a;x265_main12.a" -DEXTRA_LINK_FLAGS=-L. \
    -DCMAKE_EXE_LINKER_FLAGS=-static -DCMAKE_LINK_SEARCH_START_STATIC=ON -DCMAKE_LINK_SEARCH_END_STATIC=ON
ninja -C 8
strip -o /out/x265 8/x265
