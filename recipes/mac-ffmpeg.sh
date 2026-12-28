#!/bin/bash
# FFmpeg for the Mac in one program that needs only the system's libraries, with what Synmux uses. $SRC is FFmpeg.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/mac-parts.sh"
# the versions of Patman's that are in state.json
X264=518da5b681a7a2c60afd91703778aeca426e9616     X264_VERSION=0.165.3223+44
X265=1e85ca6eb3e2a287ee3f3df6399bb142d1f93b0b     X265_VERSION=4.3+22+73
VMAF=f85a853692a8c730d0270cd733c8bb30b5b93b7c     # 3.2.1
ZIMG=f819b14e8f39d1282400b0d9543e8ef73c1b2bbd     # 3.0.6
FREETYPE=37515cf56ba3349656049edbed89ffc6f6466f2d # 2.15.0
FRIBIDI=15393e4937aa95bcf865d92143735746aeb654fa  # 1.0.18
HARFBUZZ=ed51d202cfd0c29372d3ee056eb0dc715688a410 # 15.2.0
LIBASS=4a05d8127f525943ebf45fdc6497c9e665947f0d   # 0.17.5
DAV1D=fea5342874fecce9020b0580073962b1e4999b15    # 1.6.0
AVISYNTH=523370a39933e2f9c208a5d74c1d35d43d177a76 # 3.7.6, its headers only
get https://github.com/Patman86/x264-Mod-by-Patman $X264 "$OUT"
get https://github.com/Patman86/x265-Mod-by-Patman $X265 "$OUT"
get https://github.com/Netflix/vmaf $VMAF "$OUT"
get https://github.com/sekrit-twc/zimg $ZIMG "$OUT"
get https://gitlab.freedesktop.org/freetype/freetype.git $FREETYPE "$OUT"
get https://github.com/fribidi/fribidi $FRIBIDI "$OUT"
get https://github.com/harfbuzz/harfbuzz $HARFBUZZ "$OUT"
get https://github.com/libass/libass $LIBASS "$OUT"
get https://code.videolan.org/videolan/dav1d.git $DAV1D "$OUT"
get https://github.com/AviSynth/AviSynthPlus $AVISYNTH "$OUT"
# only what is built here: nothing of /opt/homebrew
export PKG_CONFIG_LIBDIR=$deps/lib/pkgconfig

# neither finds its version without the history
cd x264-Mod-by-Patman
cat > version.sh <<END
#!/bin/sh
echo '#define X264_VERSION " r${X264_VERSION##*.}"'
echo '#define X264_POINTVER "$X264_VERSION"'
END
chmod +x configure version.sh config.guess config.sub tools/*.sh
./configure "${x264_flags[@]}" --enable-static --disable-cli --prefix="$deps"
make -j"$jobs" install-lib-static
cd ..
rm -rf x265-Mod-by-Patman/.git
printf 'repositorychangeset: %s\nreleasetagdistance: 0\nreleasetag: %s\n' $X265 $X265_VERSION > x265-Mod-by-Patman/x265Version.txt
x265_build "$PWD/x265-Mod-by-Patman"
cmake --install 8
# the library of 8 bits alone does not hold the other two
/usr/bin/libtool -static -o "$deps/lib/libx265.a" 8/libx265.a 10/libx265.a 12/libx265.a

mes() { # source folder, more options
    meson setup "$(basename "$1")-build" "$1" --prefix="$deps" --libdir=lib --buildtype=release --default-library=static \
        --wrap-mode=nofallback "${@:2}"
    meson install -C "$(basename "$1")-build"
}
# the float features are for cambi
mes vmaf/libvmaf -Denable_tests=false -Denable_docs=false -Denable_tools=false -Dbuilt_in_models=true -Denable_float=true
mes freetype -Dzlib=internal -Dbzip2=disabled -Dpng=disabled -Dbrotli=disabled -Dharfbuzz=disabled -Dtests=disabled
mes fribidi -Ddocs=false -Dbin=false -Dtests=false
mes harfbuzz -Dfreetype=enabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dchafa=disabled -Dpng=disabled -Dzlib=disabled \
    -Dicu=disabled -Dgraphite2=disabled -Dcoretext=disabled -Draster=disabled -Dvector=disabled -Dgpu=disabled -Dsubset=disabled \
    -Dtests=disabled -Dintrospection=disabled -Ddocs=disabled -Dutilities=disabled
# fonts come from CoreText: no fontconfig
mes libass -Dcoretext=enabled -Dfontconfig=disabled -Dlibunibreak=disabled -Dtest=disabled -Dcompare=disabled -Dprofile=disabled \
    -Dfuzz=disabled -Dcheckasm=disabled
mes dav1d -Denable_tools=false -Denable_tests=false -Denable_examples=false
(cd zimg && LIBTOOLIZE=glibtoolize ./autogen.sh && ./configure --prefix="$deps" --enable-static --disable-shared STL_LIBS=-lc++ \
    && make -j"$jobs" install)
# its version comes from the newest tag, which was not fetched
git -C AviSynthPlus tag v3.7.6
cmake -S AviSynthPlus -B avisynth-build -G Ninja -DHEADERS_ONLY=ON -DCMAKE_INSTALL_PREFIX="$deps"
cmake --build avisynth-build --target VersionGen
cmake --install avisynth-build

mkdir ffmpeg-build && cd ffmpeg-build
# threads count as detected by itself too, and VideoToolbox needs them
"$SRC/configure" --disable-autodetect --enable-gpl --enable-version3 --enable-static --disable-shared --disable-ffplay \
    --disable-ffprobe --disable-doc --disable-network --disable-debug --enable-pthreads --enable-zlib --enable-bzlib \
    --enable-iconv --enable-videotoolbox --enable-audiotoolbox --enable-libx264 --enable-libx265 --enable-libvmaf \
    --enable-libzimg --enable-libass --enable-libfreetype --enable-libfribidi --enable-libharfbuzz --enable-libdav1d \
    --enable-avisynth --pkg-config-flags=--static --extra-cflags="-I$deps/include" --extra-ldflags="-L$deps/lib" \
    --extra-libs="-lc++ -liconv" || { tail -n 60 ffbuild/config.log; exit 1; }
make -j"$jobs" ffmpeg
cp ffmpeg "$OUT/ffmpeg"
seal "$OUT/ffmpeg"
