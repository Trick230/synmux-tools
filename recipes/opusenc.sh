#!/bin/bash
# opusenc in one program that needs no library of the system. /src is libopus, which gives the version;
# the rest is fixed: it changes rarely, and opus-tools has had no release since 2018.
set -euo pipefail
OGG=be05b13e98b048f0b5a0f5fa8ce514d56db5f822        # 1.3.6
FLAC=1507800de4b70e21be71f38caa0d9079d0bc6e45       # 1.5.0
LIBOPUSENC=0dba1bea736ab8bb811409dce80c994a00a2ced9 # 0.3
OPUS_TOOLS=41105874ca3003e179404d2d81b6b30cc0cf5242 # 2026-11-07
apt-get -qq update && apt-get -qq install -y --no-install-recommends git ca-certificates gcc g++ cmake ninja-build > /dev/null
mkdir -p /build/deps /out/source && cd /build
get() { # repository, commit: its source is published too
    git init -q "$1"
    for wait in 5 20 60 0; do
        git -C "$1" fetch -q --depth 1 "https://github.com/xiph/$1" "$2" && break
        sleep $wait
    done
    git -C "$1" -c advice.detachedHead=false checkout -q "$2"
    mkdir "/out/source/$1" && git -C "$1" archive HEAD | tar -x -C "/out/source/$1"
}
get ogg $OGG; get flac $FLAC; get libopusenc $LIBOPUSENC; get opus-tools $OPUS_TOOLS
lib() { # source, more options
    cmake -S "$1" -B "$(basename "$1")-build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_PREFIX_PATH=/build/deps \
        -DCMAKE_INSTALL_PREFIX=/build/deps -DCMAKE_INSTALL_LIBDIR=lib "${@:2}"
    ninja -C "$(basename "$1")-build" install
}
lib /src
lib ogg -DBUILD_TESTING=OFF
lib flac -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF -DINSTALL_MANPAGES=OFF
flags=(-O2 -Ideps/include -Ideps/include/opus -Ilibopusenc/include -DHAVE_INTTYPES_H -DHAVE_FSEEKO -DHAVE_CLOCK_GETTIME)
mkdir objects && cd objects
gcc "${flags[@]/#-I/-I../}" -c -DOPE_BUILD -DRANDOM_PREFIX=libopusenc -DOUTSIDE_SPEEX -DRESAMPLE_FULL_SINC_TABLE -DOP_HAVE_LRINTF \
    -DHAVE_SYS_RANDOM_H -DHAVE_GETRANDOM '-DPACKAGE_NAME="libopusenc"' '-DPACKAGE_VERSION="0.3"' ../libopusenc/src/*.c
cd ..
gcc "${flags[@]}" -static -s -o /out/opusenc -DVAR_ARRAYS -DHAVE_LIBFLAC -DFLAC__NO_DLL '-DPACKAGE_NAME="opus-tools"' '-DPACKAGE_VERSION="0.2"' \
    -Iopus-tools/src -Iopus-tools/win32 opus-tools/src/{opus_header,opusenc,tagcompare,audio-in,diag_range,flac}.c objects/*.o \
    -Ldeps/lib -lFLAC -logg -lopus -lm -lpthread
