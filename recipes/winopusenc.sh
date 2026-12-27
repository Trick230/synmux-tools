#!/bin/bash
# opusenc.exe in one file that needs nothing installed, on Windows with Visual Studio's clang. $SRC is libopus, which
# gives the version. Not with gcc: its AVX code for Windows can crash (GCC bug 54412).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/opus-parts.sh"
mkdir -p "$WORK" && cd "$WORK"
get_all "$OUT"
export CFLAGS=-w # flac asks clang for every warning there is
read -ra how <<< "${CMAKE_HOW--A x64 -T ClangCL}"
build() { # target, source, more options
    local to; to=$1-build
    cmake -S "$2" -B "$to" "${how[@]}" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_PREFIX_PATH="$PWD/deps" \
        -DCMAKE_INSTALL_PREFIX="$PWD/deps" -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_POLICY_DEFAULT_CMP0091=NEW -DCMAKE_MSVC_RUNTIME_LIBRARY=MultiThreaded "${@:3}"
    cmake --build "$to" --config Release --parallel --target "$1"
    cmake --install "$to" --config Release
}
build opus "$SRC" -DOPUS_STATIC_RUNTIME=ON
build ogg ogg -DBUILD_TESTING=OFF
build FLAC flac -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF -DINSTALL_MANPAGES=OFF
build opusenc "$here/winopusenc" -DPARTS="$PWD"
cp deps/bin/opusenc.exe "$OUT/"
