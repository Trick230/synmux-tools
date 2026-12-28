#!/bin/bash
# Runs in an older system than the builds': test.sh TOOL VERSION, with the build in /out and ffmpeg in /ffmpeg. On Windows
# $OUT and $FFMPEG say where they are, and on the Mac too. A mac-* tool has the tests of its tool.
set -euo pipefail
tool=$1 version=$2 out=${OUT:-/out} ff=${FFMPEG:-/ffmpeg/ffmpeg}
name=${tool#mac-}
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
has() { # kind of -h, how its help begins, the names. FFmpeg ends well for an unknown one too: the text is what counts
    local n
    for n in "${@:3}"; do
        "$ff" -hide_banner -h "$1=$n" > help.txt 2> /dev/null || true
        grep -qE "^$2 $n( \[|\$)" help.txt || fail "no $1 $n"
    done
}
if [ "$name" != "$tool" ]; then
    # what every Mac program must be: nothing but the system's libraries, signed, arm64, for macOS 15
    file="$out/$name"
    [ "$name" != avisynth ] || file="$out/libavisynth.dylib"
    own=$(otool -D "$file" | tail -n +2)
    foreign=$(otool -L "$file" | tail -n +2 | awk '{ print $1 }' | grep -vE '^(/usr/lib/|/System/)' | grep -vxF -- "${own:-none}" || true)
    [ -z "$foreign" ] || fail "it needs $foreign"
    codesign -v "$file" || fail "its signature is broken"
    arch=$(lipo -archs "$file")
    [ "$arch" = arm64 ] || fail "it is for $arch"
    minos=$(otool -l "$file" | awk '$1 == "minos" { print $2 }')
    [ "$minos" = 15.0 ] || fail "it is for macOS $minos, not 15.0"
fi
case $name in
ffmpeg)
    ff="$out/ffmpeg"
    v=$("$ff" -version)
    case $v in "ffmpeg version N-$version-g"*) ;; *) fail "it does not say version N-$version: $v" ;; esac
    has filter Filter bwdif crop scale setpts setparams format settb scdet metadata cropdetect aresample aformat select \
        split showinfo testsrc2 anullsrc zscale tonemap libvmaf subtitles ass overlay movie pad astats psnr
    has encoder Encoder ffv1 rawvideo pcm_f32le flac srt ass mov_text libx264 libx265 h264_videotoolbox hevc_videotoolbox
    has decoder Decoder h264 hevc av1 libdav1d ffv1
    has demuxer Demuxer avisynth
    has bsf "Bit stream filter" setts trace_headers filter_units aac_adtstoasc
    clip yuv420p10le
    "$ff" -v error -nostdin -y -i in.y4m -c:v ffv1 ffv1.mkv
    for f in in.y4m ffv1.mkv; do "$ff" -v error -nostdin -i $f -f framemd5 - | grep -v '^#' | awk '{ print $NF }' > $f.md5; done
    [ "$(wc -l < ffv1.mkv.md5)" -eq 30 ] && cmp -s in.y4m.md5 ffv1.mkv.md5 || fail "FFV1 changes the pictures"
    for codec in libx264 libx265; do
        "$ff" -v error -nostdin -y -i in.y4m -c:v $codec -preset fast -crf 16 -pix_fmt yuv420p10le $codec.mkv
        close $codec.mkv
    done
    for model in vmaf_v0.6.1 vmaf_4k_v0.6.1; do
        "$ff" -nostdin -hide_banner -i in.y4m -i in.y4m \
            -lavfi "[0:v][1:v]libvmaf=model=version=$model:feature=name=cambi:log_fmt=json:log_path=$model.json" -f null - 2> log.txt \
            || fail "$(tail -3 log.txt)"
        score=$(grep -o 'VMAF score: [0-9.]*' log.txt | tail -1 | cut -d' ' -f3)
        echo "$model: $score"
        awk "BEGIN { exit !($score > 90) }" || fail "$model gives $score for an identical clip"
        grep -q '"cambi"' $model.json || fail "no cambi"
    done
    printf '1\n00:00:00,000 --> 00:00:02,000\nSubtitle test\n' > a.srt
    for filter in null subtitles=a.srt; do
        "$ff" -v error -nostdin -y -f lavfi -i color=black:size=640x360:rate=24 -frames:v 10 -vf $filter -f framemd5 $filter.md5
    done
    if cmp -s null.md5 subtitles=a.srt.md5; then fail "the subtitles are not drawn"; fi
    hdr="format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc:range=tv"
    hdr="$hdr,zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0"
    for map in "$hdr" "${hdr%,tonemap*}"; do
        "$ff" -v error -nostdin -y -f lavfi -i testsrc2=size=640x360:rate=24 -frames:v 5 \
            -vf "$map,zscale=t=bt709:m=bt709:r=tv,format=yuv420p" -f framemd5 ${#map}.md5 || fail "HDR is not tone mapped"
    done
    if cmp -s ${#hdr}.md5 ${#map}.md5; then fail "tonemap changes nothing"; fi ;;
x264)
    says "$("$out/x264" --version 2>&1)" "$version"
    for bits in 8 10; do
        clip "$([ $bits = 8 ] && echo yuv420p || echo yuv420p10le)"
        "$out/x264" --demuxer y4m --crf 16 --preset fast --output-depth $bits -o $bits.264 - < in.y4m 2> log.txt || fail "$(tail -3 log.txt)"
        close $bits.264
    done ;;
x265)
    says "$("$out/x265" --version 2>&1)" "$version"
    for bits in 8 10 12; do
        clip "$([ $bits = 8 ] && echo yuv420p || echo yuv420p${bits}le)"
        "$out/x265" --y4m --crf 16 --preset fast --output-depth $bits -o $bits.hevc - < in.y4m 2> log.txt || fail "$(tail -3 log.txt)"
        close $bits.hevc
    done
    knows "$out/x265" --fullhelp --dhdr10-info --dolby-vision-rpu ;;
svtav1)
    says "$("$out/SvtAv1EncApp" --version 2>&1)" "$version"
    clip yuv420p10le
    # as Synmux runs it. 4.3 reports a rate control error from preset 6 up, which Synmux notes, so only the presets in
    # normal use are tested
    for preset in 2 4; do
        "$out/SvtAv1EncApp" -i stdin --crf 18 --preset $preset --input-depth 10 --progress 0 --lineart-psy-bias 4 --texture-psy-bias 5 \
            -b $preset.ivf < in.y4m > log.txt 2>&1 || fail "$(tail -3 log.txt)"
        if grep -m1 'Svt\[error\]' log.txt; then fail "it reports an error at preset $preset"; fi
        close $preset.ivf
    done
    knows "$out/SvtAv1EncApp" --help --mastering-display --content-light --dolby-vision-rpu --hdr10plus-json ;;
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
    export LD_LIBRARY_PATH="$out" DYLD_LIBRARY_PATH="$out"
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
