#!/bin/bash
# Runs in an older system than the builds': test.sh TOOL VERSION, with the build in /out and ffmpeg in /ffmpeg.
set -euo pipefail
tool=$1 version=$2 ff=/ffmpeg/ffmpeg
cd /tmp
fail() { echo "TEST FAILED: $*" >&2; exit 1; }
says() { # text, version: the version whole, not the start of a longer one
    grep -qE "(^|[^0-9.+])v?${2//[.+]/[.+]}($|[^0-9.+]|[.+]($|[^0-9]))" <<< "$1" || fail "it does not say version $2: $1"
}
clip() { "$ff" -v error -nostdin -y -f lavfi -i "testsrc2=size=640x360:rate=24" -frames:v 30 -pix_fmt "$1" -strict -1 -f yuv4mpegpipe in.y4m; }
knows() { # program, option that lists the others, the wanted ones. SVT-AV1 may crash at the end of its help: the text is what counts
    "$1" "$2" > help.txt 2>&1 || true
    for o in "${@:3}"; do grep -q -- "$o" help.txt || fail "no $o"; done
}
close() { # encoded file: every picture there and close to the source
    [ -s "$1" ] || fail "nothing was encoded"
    "$ff" -nostdin -hide_banner -i "$1" -i in.y4m -lavfi '[0:v]settb=1/24,setpts=N[a];[1:v]settb=1/24,setpts=N[b];[a][b]psnr' -f null - 2> log.txt \
        || fail "it cannot be decoded: $(tail -3 log.txt)"
    # psnr repeats the last picture of a shorter one, so they are counted apart
    local n; n=$("$ff" -v error -nostdin -i "$1" -map 0:v -f framemd5 - | grep -vc '^#')
    [ "$n" = 30 ] || fail "$n pictures of 30"
    local db; db=$(grep -o 'average:[0-9.inf]*' log.txt | tail -1 | cut -d: -f2)
    echo "$1: $db dB"
    [ "$db" = inf ] || awk "BEGIN { exit !($db > 35) }" || fail "$db dB"
}
case $tool in
x264)
    says "$(/out/x264 --version 2>&1)" "$version"
    for bits in 8 10; do
        clip "$([ $bits = 8 ] && echo yuv420p || echo yuv420p10le)"
        /out/x264 --demuxer y4m --crf 16 --preset fast --output-depth $bits -o $bits.264 - < in.y4m 2> log.txt || fail "$(tail -3 log.txt)"
        close $bits.264
    done ;;
x265)
    says "$(/out/x265 --version 2>&1)" "$version"
    for bits in 8 10 12; do
        clip "$([ $bits = 8 ] && echo yuv420p || echo yuv420p${bits}le)"
        /out/x265 --y4m --crf 16 --preset fast --output-depth $bits -o $bits.hevc - < in.y4m 2> log.txt || fail "$(tail -3 log.txt)"
        close $bits.hevc
    done
    knows /out/x265 --fullhelp --dhdr10-info --dolby-vision-rpu ;;
svtav1)
    says "$(/out/SvtAv1EncApp --version 2>&1)" "$version"
    clip yuv420p10le
    for preset in 4 8; do
        /out/SvtAv1EncApp -i stdin --preset $preset --crf 16 -b $preset.ivf < in.y4m > log.txt 2>&1 || fail "$(tail -3 log.txt)"
        close $preset.ivf
    done
    knows /out/SvtAv1EncApp --help --dolby-vision-rpu --hdr10plus-json ;;
avisynth)
    export LD_LIBRARY_PATH=/out
    printf 'ColorBars(320, 240, pixel_type="YV12")\nTrim(0, 29)\nFlipHorizontal()\nFlipHorizontal()\nBilinearResize(640, 360)\n' > good.avs
    "$ff" -v error -nostdin -y -f avisynth -i good.avs -map 0:v -strict -1 -f yuv4mpegpipe in.y4m || fail "a script does not open"
    [ "$("$ff" -v error -nostdin -i in.y4m -f framemd5 - | grep -vc '^#')" = 30 ] || fail "pictures are missing"
    printf 'BlankClip()\nAssert(false, "the message")\n' > bad.avs
    if "$ff" -v error -nostdin -f avisynth -i bad.avs -f null - 2> log.txt; then fail "a wrong script passes"; fi
    grep -q 'the message' log.txt || fail "the message of a wrong script is lost"
    printf 'v = VersionString()\nAssert(false, v)\n' > version.avs
    "$ff" -v error -nostdin -f avisynth -i version.avs -f null - 2> log.txt || true
    says "$(cat log.txt)" "$version" ;;
*) fail "no test for $tool" ;;
esac
echo "TEST PASSED: $tool $version"
