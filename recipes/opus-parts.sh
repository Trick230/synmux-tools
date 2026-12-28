# What opusenc is made of besides libopus, for opusenc.sh and winopusenc.sh. All of it is fixed: it changes rarely, and
# opus-tools has had no release since 2018.
OGG=be05b13e98b048f0b5a0f5fa8ce514d56db5f822        # 1.3.6
FLAC=1507800de4b70e21be71f38caa0d9079d0bc6e45       # 1.5.0
LIBOPUSENC=0dba1bea736ab8bb811409dce80c994a00a2ced9 # 0.3
OPUS_TOOLS=41105874ca3003e179404d2d81b6b30cc0cf5242 # 2026-11-07
get() { # repository (xiph's, or an address), commit, folder of the result: its source is published too
    local url name
    case $1 in *://*) url=$1 ;; *) url=https://github.com/xiph/$1 ;; esac
    name=$(basename "$url" .git)
    git init -q "$name"
    for wait in 5 20 60 0; do
        git -C "$name" fetch -q --depth 1 "$url" "$2" && break
        sleep $wait
    done
    git -C "$name" -c advice.detachedHead=false checkout -q "$2"
    mkdir -p "$3/source/$name" && git -C "$name" archive HEAD | tar -x -C "$3/source/$name"
}
get_all() { get ogg $OGG "$1"; get flac $FLAC "$1"; get libopusenc $LIBOPUSENC "$1"; get opus-tools $OPUS_TOOLS "$1"; }
