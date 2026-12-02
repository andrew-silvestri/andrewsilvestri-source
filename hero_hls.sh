#!/usr/bin/env bash
# The home page's film: one piano-studio render -> site/assets/<name>/ (HLS).
#
#     ./hero_hls.sh render.mp4 nocturne-v10 [workdir]
#
# 720p30 at most (Andrew, 2026-12-01). FPS=24 for a 24 fps render (2026-12-02):
# never resample up, it only duplicates frames. It was 1080p60 for a day: 77 MB against
# 31, for the same two minutes.
#
# Under Git Bash, with ffmpeg (libsvtav1, libx264) on PATH. Use a NEW name for a
# new render and point data-hls in site/index.html at it: the segments are not cache-stamped (hero-video.js).
# Keyframes are every 4 s in every version, so the player can change version at
# any segment; the audio is encoded once and copied, for the same reason.
# -level and -refs: x264 veryslow takes 16 references, which is level 5.0 at 720p
# and more than a phone decoder promises.
# The small AV1 is 576 and not 540: an AMD 780M decoding 540-line AV1 in hardware
# paints the top 8 rows green (Chrome, 2026-12-01). 576 and 720 are clean.
set -euo pipefail
SRC="$1"; NAME="$2"; WORK="${3:-$(mktemp -d)}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$HERE/site/assets/$NAME"
LEN="${LEN:-121}"; FADE="${FADE:-119.5}"; FPS="${FPS:-30}"; G=$((FPS*4))
F="nice -n 19 ffmpeg -nostdin -v error -y"
X264="-c:v libx264 -preset veryslow -pix_fmt yuv420p -sc_threshold 0 -flags +cgop"
AV1="-c:v libsvtav1 -preset 4 -g $G -pix_fmt yuv420p10le"
[ ! -e "$OUT" ] || { echo "exists: $OUT (take a new name)" >&2; exit 1; }
cd "$WORK"
[ -s a.m4a ]     || $F -i "$SRC" -vn -t "$LEN" -af "afade=t=in:d=0.05,afade=t=out:st=$FADE:d=1.5" -c:a aac -b:a 128k a.m4a
[ -s h540.mp4 ]  || $F -i "$SRC" -an -t "$LEN" -vf "scale=960:-2:flags=lanczos,fps=$FPS" $X264 -crf 31 -level 3.1 -refs 4 -g $G -keyint_min $G -maxrate 2500k -bufsize 5000k h540.mp4
[ -s h720.mp4 ]  || $F -i "$SRC" -an -t "$LEN" -vf "scale=1280:-2:flags=lanczos,fps=$FPS" $X264 -crf 30 -level 3.1 -refs 4 -g $G -keyint_min $G -maxrate 5000k -bufsize 10000k h720.mp4
[ -s a576.mp4 ]  || $F -i "$SRC" -an -t "$LEN" -vf "scale=1024:-2:flags=lanczos,fps=$FPS" $AV1 -crf 54 a576.mp4
[ -s a720.mp4 ]  || $F -i "$SRC" -an -t "$LEN" -vf "scale=1280:-2:flags=lanczos,fps=$FPS" $AV1 -crf 52 a720.mp4
mkdir -p "$OUT"
for v in h540 h720 a576 a720; do
  # Segments are named .mp4 (they are), which git and the hosts already know.
  (cd "$OUT" && $F -i "$WORK/$v.mp4" -i "$WORK/a.m4a" -map 0:v -map 1:a -c copy -f hls -hls_time 4 \
    -hls_playlist_type vod -hls_segment_type fmp4 -hls_flags independent_segments \
    -hls_fmp4_init_filename "$v-init.mp4" -hls_segment_filename "$v-%02d.mp4" "$v.m3u8")
done
python - "$OUT" "$FPS" <<'PY'
import glob, os, re, sys
out, FPS = sys.argv[1], int(sys.argv[2])
def inf(v, size, codec, fps):
    t = open(f"{out}/{v}.m3u8", encoding="utf-8").read()
    open(f"{out}/{v}.m3u8", "w", encoding="utf-8", newline="\n").write(t)
    segs = re.findall(r"#EXTINF:([\d.]+),\s*\n(\S+)", t)
    rate = [(os.path.getsize(f"{out}/{f}") * 8, float(d)) for d, f in segs]
    peak = max(b / d for b, d in rate if d > 1)
    mean = sum(b for b, _ in rate) / sum(d for _, d in rate)
    return (f'#EXT-X-STREAM-INF:BANDWIDTH={peak:.0f},AVERAGE-BANDWIDTH={mean:.0f},RESOLUTION={size},'
            f'FRAME-RATE={fps}.000,CODECS="{codec},mp4a.40.2"\n{v}.m3u8\n')
h540 = inf("h540", "960x540", "avc1.64001f", FPS)
h720 = inf("h720", "1280x720", "avc1.64001f", FPS)
a576 = inf("a576", "1024x576", "av01.0.04M.10", FPS)
a720 = inf("a720", "1280x720", "av01.0.05M.10", FPS)
for name, body in (("av1", a720 + a576), ("h264", h720 + h540), ("phone", h540)):
    open(f"{out}/{name}.m3u8", "w", encoding="utf-8", newline="\n").write(
        "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n" + body)
PY
du -sh "$OUT"
