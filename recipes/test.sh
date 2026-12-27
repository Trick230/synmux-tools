#!/bin/bash
# Runs in an older system than the builds': test.sh TOOL VERSION, with the build in /out and ffmpeg in /ffmpeg. On Windows
# $OUT and $FFMPEG say where they are.
set -euo pipefail
tool=$1 version=$2 out=${OUT:-/out} ff=${FFMPEG:-/ffmpeg/ffmpeg}
cd "$(mktemp -d)"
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
    # as Synmux runs it. 4.3 reports a rate control error from preset 6 up, which Synmux notes, so only the presets in
    # normal use are tested
    for preset in 2 4; do
        /out/SvtAv1EncApp -i stdin --crf 18 --preset $preset --input-depth 10 --progress 0 --lineart-psy-bias 4 --texture-psy-bias 5 \
            -b $preset.ivf < in.y4m > log.txt 2>&1 || fail "$(tail -3 log.txt)"
        if grep -m1 'Svt\[error\]' log.txt; then fail "it reports an error at preset $preset"; fi
        close $preset.ivf
    done
    knows /out/SvtAv1EncApp --help --mastering-display --content-light --dolby-vision-rpu --hdr10plus-json ;;
opusenc | winopusenc)
    says "$("$out/opusenc" --version 2>&1)" "$version"
    "$ff" -v error -nostdin -y -f lavfi -i "sine=440:duration=2:sample_rate=48000,volume=4" -ac 2 -c:a pcm_f32le in.wav
    "$ff" -v error -nostdin -y -i in.wav in.flac
    for from in wav flac; do
        # a name that no code page of Windows holds whole
        "$out/opusenc" --bitrate 128 - "é日本 $from.opus" < in.$from 2> log.txt || fail "$(tail -3 log.txt)"
        mv "é日本 $from.opus" $from.opus
        # what is left after taking the source away
        "$ff" -nostdin -hide_banner -i $from.opus -i in.wav -lavfi '[1:a]aeval=-val(0)|-val(1)[n];[0:a][n]amix=normalize=0,volumedetect' -f null - 2> log.txt \
            || fail "it cannot be decoded: $(tail -3 log.txt)"
        db=$(grep -o 'mean_volume: [-0-9.]*' log.txt | tail -1 | cut -d' ' -f2)
        samples=$(grep -o 'n_samples: [0-9]*' log.txt | tail -1 | cut -d' ' -f2)
        echo "$from: $samples samples, $db dB from the source"
        [ "$samples" = 192000 ] || fail "$samples samples of 192000"
        awk "BEGIN { exit !($db < -40) }" || fail "$db dB"
    done
    # Microsoft's runtime must be inside it
    if [ $tool = winopusenc ] && grep -qaiE '(vcruntime|msvcp|api-ms-win-crt)[-0-9a-z_]*\.dll' "$out/opusenc.exe"; then fail "it needs Microsoft's runtime"; fi ;;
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
