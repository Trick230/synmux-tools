# What the Mac's recipes share, for macOS 15 on Apple silicon. Sourced after $here is set; macOS has bash 3.2 and BSD tools.
export MACOSX_DEPLOYMENT_TARGET=15.0
unset CPATH LIBRARY_PATH PKG_CONFIG_PATH
. "$here/opus-parts.sh" # get()
jobs=$(sysctl -n hw.ncpu)
# nothing of Homebrew but its programs
apart=-DCMAKE_IGNORE_PATH="/opt/homebrew/include;/opt/homebrew/lib"
mkdir -p "$WORK" && cd "$WORK"
deps=$PWD/deps
seal() { # program or library, options of strip. macOS runs nothing with a broken signature
    strip "${@:2}" "$1"
    codesign --force -s - "$1"
}
x264_flags=(--bit-depth=all --chroma-format=all --disable-lavf --disable-swscale --disable-ffms --disable-gpac --disable-lsmash
    --disable-avs --disable-vpy --disable-opencl)
x265_build() { # its repository: the program in 8/, with 10 and 12 bits linked in. No Mac has SVE
    local flags deep
    flags=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DENABLE_SHARED=OFF -DENABLE_HDR10_PLUS=ON -DENABLE_SVE=OFF -DENABLE_SVE2=OFF
        -DENABLE_SVE2_BITPERM=OFF -DCMAKE_INSTALL_PREFIX="$deps")
    deep=(-DHIGH_BIT_DEPTH=ON -DEXPORT_C_API=OFF -DENABLE_CLI=OFF)
    mkdir -p 8
    cmake -S "$1/source" -B 12 "${flags[@]}" "${deep[@]}" -DMAIN12=ON && ninja -C 12
    cmake -S "$1/source" -B 10 "${flags[@]}" "${deep[@]}" && ninja -C 10
    ln -sf ../10/libx265.a 8/libx265_main10.a
    ln -sf ../12/libx265.a 8/libx265_main12.a
    cmake -S "$1/source" -B 8 "${flags[@]}" -DLINKED_10BIT=ON -DLINKED_12BIT=ON \
        -DEXTRA_LIB="x265_main10.a;x265_main12.a" -DEXTRA_LINK_FLAGS=-L.
    ninja -C 8
}
