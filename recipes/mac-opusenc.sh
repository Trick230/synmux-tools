#!/bin/bash
# opusenc for the Mac, as opusenc.sh builds it. $SRC is libopus, which gives the version. macOS has no getrandom.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mac-parts.sh"
get_all "$OUT"
lib() { # source, more options
    cmake -S "$1" -B "$(basename "$1")-build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DCMAKE_PREFIX_PATH="$deps" \
        "$apart" -DCMAKE_INSTALL_PREFIX="$deps" -DCMAKE_INSTALL_LIBDIR=lib "${@:2}"
    ninja -C "$(basename "$1")-build" install
}
lib "$SRC"
lib ogg -DBUILD_TESTING=OFF
lib flac -DBUILD_CXXLIBS=OFF -DBUILD_PROGRAMS=OFF -DBUILD_EXAMPLES=OFF -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF -DINSTALL_MANPAGES=OFF
flags=(-O2 -Ideps/include -Ideps/include/opus -Ilibopusenc/include -DHAVE_INTTYPES_H -DHAVE_FSEEKO -DHAVE_CLOCK_GETTIME)
mkdir objects && cd objects
clang "${flags[@]/#-I/-I../}" -c -DOPE_BUILD -DRANDOM_PREFIX=libopusenc -DOUTSIDE_SPEEX -DRESAMPLE_FULL_SINC_TABLE -DOP_HAVE_LRINTF \
    '-DPACKAGE_NAME="libopusenc"' '-DPACKAGE_VERSION="0.3"' ../libopusenc/src/*.c
cd ..
clang "${flags[@]}" -o "$OUT/opusenc" -DVAR_ARRAYS -DHAVE_LIBFLAC -DFLAC__NO_DLL '-DPACKAGE_NAME="opus-tools"' '-DPACKAGE_VERSION="0.2"' \
    -Iopus-tools/src -Iopus-tools/win32 opus-tools/src/{opus_header,opusenc,tagcompare,audio-in,diag_range,flac}.c objects/*.o \
    -Ldeps/lib -lFLAC -logg -lopus -lm -lpthread
seal "$OUT/opusenc"
