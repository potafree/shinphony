#!/bin/bash
# NR-52a (VIDC, #593): host check of the *native* ShinFiles transcoder
# (no simulator). Generates a synthetic 1206x2622 HEVC 12.8 Mbit/s clip
# like an iPhone screen recording when ffmpeg exists, then runs
# VideoTranscoderHostTests against native-ios/Packages/ShinFiles:
# output long edge <= 1920, <= 40% of source bytes, Original unchanged,
# cancel stops fast and leaves no scratch file.
set -euo pipefail
cd "$(dirname "$0")/.."
export TMPDIR="${TMPDIR:-/tmp}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
OUT="${1:-${TMPDIR}/nr52-video-transcode-test}"
mkdir -p "$OUT"
SRC="$OUT/src-1206x2622.mov"
if command -v ffmpeg >/dev/null; then
  if [ ! -s "$SRC" ]; then
    ffmpeg -hide_banner -loglevel error -y \
      -f lavfi -i "testsrc2=size=1206x2622:rate=60:duration=5.8" \
      -f lavfi -i "sine=frequency=440:duration=5.8" \
      -c:v hevc_videotoolbox -b:v 12.6M -tag:v hvc1 -c:a aac -shortest "$SRC"
  fi
  export NR52_VIDEO_SRC="$SRC"
else
  echo "ffmpeg not found: transcode cases will skip" >&2
fi
exec nice -n 10 swift test --package-path Packages/ShinFiles \
  --filter VideoTranscoderHostTests/testNativeTranscoderOnSyntheticClip
