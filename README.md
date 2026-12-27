# synmux-tools

Linux builds (x64) of command-line tools that their projects publish only for Windows, or only for the newest
systems, and opusenc for Windows too, which its project does not publish. [Synmux](https://github.com/Trick230/Synmux) can install them, and anyone can download them from
[Releases](../../releases).

| Tool | Source | Needs |
|---|---|---|
| x264 (8 and 10 bits) | [Patman86/x264-Mod-by-Patman](https://github.com/Patman86/x264-Mod-by-Patman) | any x64 Linux |
| x265 (8, 10 and 12 bits) | [Patman86/x265-Mod-by-Patman](https://github.com/Patman86/x265-Mod-by-Patman) | any x64 Linux |
| SVT-AV1 (`SvtAv1EncApp`) | [5fish/SVT-AV1](https://github.com/5fish/SVT-AV1) | any x64 Linux, a processor with AVX2 |
| opusenc | [xiph/opus](https://github.com/xiph/opus), with [xiph/opus-tools](https://github.com/xiph/opus-tools) | any x64 Linux |
| opusenc for Windows (`winopusenc`) | the same | x64 Windows 10 or newer |
| AviSynth+ (`libavisynth.so`) | [AviSynth/AviSynthPlus](https://github.com/AviSynth/AviSynthPlus) | glibc 2.35 (Ubuntu 22.04) or newer |

## How it works

Every day `update.py` looks at the releases of these projects. For a new one it:

1. builds the code of that release, never of a branch, with the recipe in `recipes/`, inside a container (`winopusenc`: on Windows, with Visual Studio's clang);
2. tests the result on Ubuntu 22.04 (`winopusenc`: on Windows): its version, and real encodes compared with their source (for AviSynth+, scripts opened by FFmpeg);
3. publishes it only if every test passes, with its SHA-256 and the source used.

When a new series of a tool fails and nothing is published yet, the last release of the series before is built instead.

SVT-AV1 is released almost daily, so it is built at most once a week (a new series does not wait). Two releases of each tool that are over a week old are
kept, besides the newer ones.

When a build fails, the last good one stays. It is tried again on the next two days, then once a week (SVT-AV1: once a week from the start). After two weeks
without success an issue opens, and it closes by itself when a build succeeds.

## Running it by hand

**Actions → Build → Run workflow** looks for new releases at once. `python3 tests.py` tests the decisions of `update.py`
without network.

## Licences

The recipes and scripts of this repository come with no warranty. Each tool keeps its own licence, which is in its archive.
The source of each build is attached to its release.
