#!/bin/bash
# SVT-AV1 the way 5fish builds it (github.com/Akatmks/build-svt-av1): clang, LTO, a profile from real encodes,
# x86-64-v3 (AVX2), Dolby Vision and HDR10+. Linked statically, so it needs no library of the system.
set -euo pipefail
DOVI=libdovi-3.5.0 HDR10PLUS=libhdr10plus-2.1.5
CARGO_C=https://github.com/lu-zero/cargo-c/releases/download/v0.10.28/cargo-c-x86_64-unknown-linux-musl.tar.gz
CARGO_C_SHA=debde8114216946e3f48cd8ec0c92e79734ec728baacd73e99d2889b56f18b3b
apt-get -qq update && apt-get -qq install -y --no-install-recommends \
    git curl ca-certificates clang lld llvm libclang-rt-dev g++ cmake ninja-build nasm pkg-config ffmpeg rustc-1.91 cargo-1.91 > /dev/null
git config --global --add safe.directory '*'
export PATH=/usr/lib/rust-1.91/bin:$PATH RUSTFLAGS="-Ctarget-cpu=x86-64-v3 -Copt-level=3"
mkdir -p /build/deps && cd /build
curl -fsSL --retry 5 -o cargo-c.tar.gz "$CARGO_C"
echo "$CARGO_C_SHA  cargo-c.tar.gz" | sha256sum -c --quiet
tar -xzf cargo-c.tar.gz -C /usr/local/bin
rust_lib() { # repository, tag, folder
    git clone -q --depth 1 -c advice.detachedHead=false -b "$2" "https://github.com/quietvoid/$1" "$1"
    (cd "$1/$3" && cargo cinstall --locked --release --library-type staticlib --prefix /build/deps --libdir lib)
    # both are linked into a GPL program: their source goes with it, and that of the crates they use here
    mkdir -p "/out/source/$1/crates"
    git -C "$1" archive HEAD | tar -x -C "/out/source/$1" --exclude=assets
    (cd "$1/$3" && cargo tree --locked -e normal --features capi --target x86_64-unknown-linux-gnu --prefix none --format '{p}') > crates.txt
    sed -nE 's/^([^ ]+) v([^ ]+)( \(proc-macro\))?( \(\*\))?$/\1-\2/p' crates.txt | sort -u | while read -r crate; do
        cp -r /root/.cargo/registry/src/*/"$crate" "/out/source/$1/crates/"
    done
}
rust_lib dovi_tool "$DOVI" dolby_vision
rust_lib hdr10plus_tool "$HDR10PLUS" hdr10plus
export PKG_CONFIG_PATH=/build/deps/lib/pkgconfig

cp -r /src svt && cd svt
cflags="-DNDEBUG -O3 -march=x86-64-v3 -mtune=znver2 -mno-gather -flto=thin -fno-stack-protector -fno-semantic-interposition -fno-pic -fno-pie"
cflags+=" -DLIBDOVI_FOUND=1 -DLIBHDR10PLUS_RS_FOUND=1 $(pkg-config --cflags --static dovi hdr10plus-rs)"
ldflags="-static -fuse-ld=lld -flto=thin -Wl,-O3 -Wl,--gc-sections -Wl,--strip-all"
libs="$(pkg-config --libs --static dovi hdr10plus-rs | sed 's/-lgcc_s/-lgcc_eh/g')"
build() { # folder, more flags
    cmake -B "$1" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
        -DBUILD_SHARED_LIBS=OFF -DBUILD_APPS=ON -DSVT_AV1_LTO=OFF -DCMAKE_C_FLAGS_RELEASE="$cflags $2" \
        -DCMAKE_CXX_FLAGS_RELEASE="$cflags $2" -DCMAKE_EXE_LINKER_FLAGS_RELEASE="$ldflags $2" \
        -DCMAKE_C_STANDARD_LIBRARIES="$libs" -DCMAKE_CXX_STANDARD_LIBRARIES="$libs" \
        -DCMAKE_RUNTIME_OUTPUT_DIRECTORY="/build/$1" -DCMAKE_OUTPUT_DIRECTORY="/build/$1"
    ninja -C "$1"
}
build gen "-fprofile-generate=/build/profile"
sample() { ffmpeg -v error -nostdin -y -f lavfi -i "$2" -frames:v "$3" -pix_fmt yuv420p10le -strict -1 "/build/$1.y4m"; }
sample zoom "mandelbrot=size=1280x720:rate=24,noise=alls=6:allf=t" 48
sample turn "testsrc2=size=1280x720:rate=24,rotate=0.02*n,noise=alls=10:allf=t" 48
sample cells "life=size=640x360:rate=24:mold=10:life_color=#C83232:death_color=#3264C8,scale=1280x720:flags=bicubic,gblur=2" 48
for v in zoom turn cells; do
    for p in 2:12 4:48 6:48 8:48; do # preset:pictures, the slowest with fewer
        "$(find /build/gen -name SvtAv1EncApp -type f)" -i "/build/$v.y4m" -b /dev/null --preset "${p%:*}" -n "${p#*:}" --crf 20 > /dev/null 2>&1
    done
done
llvm-profdata merge -o /build/all.profdata /build/profile/*.profraw
build use "-fprofile-use=/build/all.profdata -Wno-profile-instr-unprofiled -Wno-profile-instr-out-of-date"
cp "$(find /build/use -name SvtAv1EncApp -type f)" /out/SvtAv1EncApp
