#!/bin/bash
# render-anim.sh - render a frame-driven HTML animation to video (H.264 or ProRes 4444 with alpha).
#
# Why frame-driven: recording a live animation with a screen capture is non-deterministic; the same
# page renders differently under load. Here the page is asked to display an explicit point in time
# (?t=0..1), screenshotted, and the frames are assembled by ffmpeg. Same input, same bytes out.
#
# The template must honour a frame-driven mode: ?headless=1&t=0..1 (or a native ?t= only).
#
# Usage:
#   render-anim.sh <in.html> <out.mp4|out.mov> [--dur S] [--fps N] [--size WxH] [--scale N]
#                  [--query "k=v&k2=v2"] [--alpha] [--no-headless-param]
#   --dur    animation length in seconds (default 2; match your template's DURATION_MS)
#   --fps    preview frames per second (default 12; higher = slower, one Chrome run per frame)
#   --size   viewport, WxH (default 1080x1920)
#   --scale  device scale factor (default 1; use 2 for retina-density output)
#   --alpha  ProRes 4444 with an alpha channel (write to .mov) instead of H.264
#   --query  extra URL parameters passed to the template
#   --no-headless-param  do not append headless=1 (for templates that are natively ?t=-driven)
#
# Exit: 0 OK | 2 render failure | 5 usage error. Tested on macOS (bash 3.2, BSD userland).

export LC_ALL=C

# Find a Chromium-family browser. CHROME_BIN wins; otherwise try the usual names on PATH first
# (that covers Linux and CI) and fall back to the macOS app bundles, which are not on PATH.
find_chrome() {
  if [ -n "${CHROME_BIN:-}" ]; then printf '%s' "$CHROME_BIN"; return; fi
  for c in google-chrome google-chrome-stable chromium chromium-browser chrome; do
    p=$(command -v "$c" 2>/dev/null) && [ -n "$p" ] && { printf '%s' "$p"; return; }
  done
  for p in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
           "/Applications/Chromium.app/Contents/MacOS/Chromium" \
           "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"; do
    [ -x "$p" ] && { printf '%s' "$p"; return; }
  done
}
CHROME=$(find_chrome)
DUR=2; FPS=12; SIZE="1080,1920"; SCALE=1; QUERY=""; ALPHA=0; HEADLESS_PARAM=1

fail() { echo "ANIM-STOP [$2]: $1" >&2; exit "$2"; }

IN="$1"; OUT="$2"; shift 2 2>/dev/null || fail "usage: render-anim.sh <in.html> <out.mp4|mov> [flags]" 5
[ -f "$IN" ] || fail "input file not found: $IN" 5
[ -n "$CHROME" ] && [ -x "$CHROME" ] || fail "no Chromium-family browser found; install Chrome or Chromium, or set CHROME_BIN" 5
# --no-sandbox is required in most containers (CI) and harmless locally for rendering local files.
SANDBOX=""
[ "${CHROME_NO_SANDBOX:-0}" = "1" ] && SANDBOX="--no-sandbox"
while [ $# -gt 0 ]; do
  case "$1" in
    --dur) DUR="$2"; shift;;
    --fps) FPS="$2"; shift;;
    --size) SIZE=$(echo "$2" | tr x ,); shift;;
    --scale) SCALE="$2"; shift;;
    --query) QUERY="$2"; shift;;
    --alpha) ALPHA=1;;
    --no-headless-param) HEADLESS_PARAM=0;;
    *) fail "unknown flag: $1" 5;;
  esac
  shift
done

N=$(awk -v d="$DUR" -v f="$FPS" 'BEGIN{n=int(d*f+0.5); if(n<2)n=2; print n}')
BASE="file://$(cd "$(dirname "$IN")" && pwd)/$(basename "$IN")"
FRAMES=$(mktemp -d "${TMPDIR:-/tmp}/anim_frames.XXXXXX")
cleanup() { [ -n "${FRAMES:-}" ] && [ -d "$FRAMES" ] && /bin/rm -rf "${FRAMES:?}"; }

i=0
while [ "$i" -lt "$N" ]; do
  T=$(awk -v i="$i" -v n="$N" 'BEGIN{printf "%.5f", i/(n-1)}')
  Q="t=$T"
  [ "$HEADLESS_PARAM" = "1" ] && Q="headless=1&$Q"
  [ -n "$QUERY" ] && Q="$Q&$QUERY"
  F=$(printf '%s/f_%04d.png' "$FRAMES" "$i")
  profile="${TMPDIR:-/tmp}/chr_anim_$$_${i}"
  # A unique profile per frame keeps parallel or repeated runs from sharing Chrome state.
  # MAP * ~NOTFOUND blocks every network request: a local template must render from local assets,
  # and a silent CDN dependency should fail loudly here rather than in production.
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars $SANDBOX \
    --host-resolver-rules="MAP * ~NOTFOUND" \
    --user-data-dir="$profile" \
    --force-device-scale-factor="$SCALE" --window-size="$SIZE" \
    --default-background-color=00000000 \
    --screenshot="$F" "$BASE?$Q" >/dev/null 2>&1 &
  pid=$!; t=0; prev=-1
  # Poll on file size rather than on process exit: headless Chrome writes the PNG and then lingers.
  # Two consecutive identical non-zero sizes mean the screenshot is fully flushed.
  while [ "$t" -lt 60 ]; do
    if [ -f "$F" ]; then
      cur=$(stat -f %z "$F" 2>/dev/null || stat -c %s "$F" 2>/dev/null || echo 0)
      [ "$cur" -gt 0 ] && [ "$cur" = "$prev" ] && break
      prev=$cur
    fi
    sleep 0.25; t=$((t+1))
  done
  kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  [ -n "${profile:-}" ] && /bin/rm -rf "${profile:?}"
  [ -f "$F" ] || { cleanup; fail "frame $i did not render ($IN, t=$T)" 2; }
  i=$((i+1))
done

if [ "$ALPHA" = "1" ]; then
  ffmpeg -nostdin -y -framerate "$FPS" -i "$FRAMES/f_%04d.png" \
    -c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le "$OUT" >/dev/null 2>&1 \
    || { cleanup; fail "ffmpeg prores failed" 2; }
else
  ffmpeg -nostdin -y -framerate "$FPS" -i "$FRAMES/f_%04d.png" \
    -c:v libx264 -pix_fmt yuv420p -vf "pad=ceil(iw/2)*2:ceil(ih/2)*2" "$OUT" >/dev/null 2>&1 \
    || { cleanup; fail "ffmpeg x264 failed" 2; }
fi
cleanup
[ -s "$OUT" ] || fail "empty output: $OUT" 2
echo "OK: $OUT ($N frames @ ${FPS}fps, ${DUR}s)"
