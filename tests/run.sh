#!/bin/bash
# run.sh - test suite for the render-qa tools.
#
# Every check is asserted BOTH ways: it must fire on the defect (positive) and stay quiet on a
# clean render (negative control). A suite that only asserts detection cannot tell you the tool
# still passes good material, and that is how a check quietly turns into a check that always fails
# or always passes.
#
# Usage: tests/run.sh
# Exit: 0 all assertions pass | 1 at least one failed.

set -u
export LC_ALL=C
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
BIN="$ROOT/bin"
FIX=$(mktemp -d "${TMPDIR:-/tmp}/render_qa_fixtures.XXXXXX")

PASS=0
FAIL=0

cleanup() { [ -n "${FIX:-}" ] && [ -d "$FIX" ] && /bin/rm -rf "${FIX:?}"; }
trap cleanup EXIT

ok()   { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }

# assert_exit <expected> <label> <command...>
assert_exit() {
  exp="$1"; label="$2"; shift 2
  out=$("$@" 2>&1); got=$?
  if [ "$got" = "$exp" ]; then ok "$label (exit $got)"
  else bad "$label: expected exit $exp, got $got"; printf '%s\n' "$out" | sed 's/^/       /'; fi
}

# assert_out <regex> <label> <command...>
assert_out() {
  pat="$1"; label="$2"; shift 2
  out=$("$@" 2>&1)
  if printf '%s' "$out" | grep -qE "$pat"; then ok "$label"
  else bad "$label: output did not match /$pat/"; printf '%s\n' "$out" | sed 's/^/       /'; fi
}

echo "render-qa test suite"
python3 -c "import PIL, numpy, scipy" 2>/dev/null || {
  echo "missing deps: pip install pillow numpy scipy" >&2; exit 1; }
python3 "$HERE/make_fixtures.py" "$FIX" >/dev/null || { echo "fixture generation failed" >&2; exit 1; }

echo "frame-geometry"
assert_exit 0 "centred card passes (negative control)" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_centered.png" 12
assert_exit 1 "off-axis card is flagged" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_offset.png" 12
assert_out "OFFSET_X" "off-axis card names the offset" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_offset.png" 12
assert_out "CLIP" "oversized card is flagged as clipped" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_clipped.png" 12
# The tolerance is expressed in pixels of a 1080-wide frame and rescaled by actual width. A
# generous tolerance must therefore accept the same offset a tight one rejects.
assert_exit 0 "generous tolerance accepts the same offset" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_offset.png" 400
# The vertical axis is informational unless a tolerance is given: a card 260 px high of centre
# passes by default and is flagged only once the caller asks for it.
assert_exit 0 "vertical offset is not flagged by default (negative control)" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_offset_y.png" 12
assert_exit 1 "vertical offset is flagged once a vertical tolerance is given" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_offset_y.png" 12 20
assert_out "OFFSET_Y" "the vertical flag names the axis" \
  bash "$BIN/frame-geometry.sh" "$FIX/geo_offset_y.png" 12 20

echo "layer-present"
assert_exit 0 "bar on every frame passes (negative control)" \
  bash "$BIN/layer-present.sh" "$FIX/frames_ok" "0,88,100,12" 90 dark
assert_exit 1 "frame without the bar is a violation" \
  bash "$BIN/layer-present.sh" "$FIX/frames_missing" "0,88,100,12" 90 dark
assert_out "VIOLATION f_0001" "the violation names the offending frame" \
  bash "$BIN/layer-present.sh" "$FIX/frames_missing" "0,88,100,12" 90 dark
# The case that produced a false pass before the adjacent-strip control existed: no bar, but a dark
# object sits where the bar would be. The tool must refuse to answer rather than pass it.
assert_exit 3 "dark object without a bar is inconclusive, not a pass" \
  bash "$BIN/layer-present.sh" "$FIX/frames_ambiguous" "0,88,100,12" 90 dark
mkdir -p "$FIX/frames_empty"
assert_exit 2 "a directory with no frames is a usage error, not a pass" \
  bash "$BIN/layer-present.sh" "$FIX/frames_empty" "0,88,100,12" 90 dark

echo "halo-metric"
assert_out "ok " "clean render reads ok (negative control)" \
  python3 "$BIN/halo-metric.py" "$FIX/halo_clean.png"
assert_out "HALO" "injected shadow is detected" \
  python3 "$BIN/halo-metric.py" "$FIX/halo_shadowed.png"
assert_exit 0 "--pair separates the clean/shadowed pair" \
  python3 "$BIN/halo-metric.py" --pair "$FIX/halo_clean.png" "$FIX/halo_shadowed.png"
# BLIND is not the same result as clean: an opaque mask filling the frame leaves the probe nowhere
# to look. Collapsing the two would make a green result mean two different things.
assert_out "BLIND" "a frame with no transparent background reports BLIND" \
  python3 "$BIN/halo-metric.py" "$FIX/halo_opaque.png"

echo "render-anim"
if [ -n "${SKIP_RENDER:-}" ]; then
  echo "  skip render-anim (SKIP_RENDER set)"
else
  assert_exit 0 "frame-driven template renders to mp4" \
    bash "$BIN/render-anim.sh" "$FIX/template.html" "$FIX/out.mp4" --dur 1 --fps 4 --size 540x960
  assert_exit 0 "the same template renders to ProRes with alpha" \
    bash "$BIN/render-anim.sh" "$FIX/template.html" "$FIX/out.mov" --dur 1 --fps 4 --size 540x960 --alpha
  assert_exit 5 "missing input file is a usage error" \
    bash "$BIN/render-anim.sh" "$FIX/nope.html" "$FIX/x.mp4"
  [ -s "$FIX/out.mp4" ] && ok "mp4 is non-empty" || bad "mp4 is empty"
  [ -s "$FIX/out.mov" ] && ok "mov is non-empty" || bad "mov is empty"
fi

echo ""
echo "passed $PASS, failed $FAIL"
[ "$FAIL" -eq 0 ] || exit 1
