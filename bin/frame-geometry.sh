#!/bin/bash
# frame-geometry.sh - deterministic geometry measurement of a rendered PNG overlay.
#
# Position, symmetry and frame coverage are decided by measurement, not by looking at a preview.
# Per file with an alpha channel it reports: the content bounding box (pixels with alpha > 60),
# the offset of the content centre from the frame centre, the margin to the nearest edge, and the
# share of the frame the asset occupies.
#
# Usage: frame-geometry.sh <file.png|directory> [tolerance_px] [vertical_tolerance_px]
#   tolerance_px          - allowed horizontal centre offset, in pixels of a 1080-wide frame
#                           (default 12). The threshold scales with file width, so a 2x render is
#                           not penalised.
#   vertical_tolerance_px - same for the vertical axis. Omitted or "-" means the vertical offset is
#                           measured and printed but never flagged, which is the right default when
#                           assets sit at varying heights by design.
#
# Output: one row per file plus a summary.
# Exit: 0 everything within tolerance | 1 offset over tolerance | 2 usage error.
# FLAGS: OFFSET_X (asset off the vertical axis), OFFSET_Y (off the horizontal axis, only when a
#        vertical tolerance is given), TOUCH (content close to the frame edge),
#        EMPTY (under 3% of the frame, likely a failed render), CLIP (bbox reaches the frame edge).
# Tested on macOS (bash 3.2, BSD userland).

set -u
export LC_ALL=C

TARGET="${1:-}"
TOL="${2:-12}"
TOL_Y="${3:--}"
[ -n "$TARGET" ] || {
  echo "usage: frame-geometry.sh <file.png|directory> [tolerance_px] [vertical_tolerance_px]" >&2
  exit 2; }
python3 -c "import PIL, numpy" 2>/dev/null || { echo "Pillow/numpy missing (pip install pillow numpy)" >&2; exit 2; }

if [ -d "$TARGET" ]; then FILES=$(find "$TARGET" -maxdepth 1 -name '*.png' | sort); else FILES="$TARGET"; fi
[ -n "$FILES" ] || { echo "no PNG files in $TARGET" >&2; exit 2; }

printf '%s\n' "$FILES" | python3 -c '
import sys
import numpy as np
from PIL import Image

tol = float(sys.argv[1])
# "-" means the vertical axis is informational only. It is a separate argument rather than a
# default number because there is no defensible universal value: whether vertical position is a
# rule at all depends on the pipeline, and inventing a threshold would flag correct assets.
tol_y = None if sys.argv[2] == "-" else float(sys.argv[2])
files = [w.strip() for w in sys.stdin if w.strip()]
print("%-46s %9s %9s %8s %8s  %s" % ("FILE", "CENTER_X", "CENTER_Y", "MARGIN", "COVERAGE", "FLAGS"))
bad = 0
for p in files:
    im = Image.open(p).convert("RGBA")
    a = np.array(im)[:, :, 3]
    W, H = im.size
    # Threshold 60, not 8: at 8 the bounding box swallows the blurred drop shadow, which is
    # asymmetric (a large element casts a wider shadow than a small one) and produces false
    # OFFSET flags. Measured on a test asset: centre at threshold 8 = -59 px, at threshold 60 =
    # -1.75 px. Coverage is still computed from alpha > 8, because there the shadow IS the image.
    mask = a > 60
    mask_visible = a > 8
    if not mask.any():
        print("%-46s %9s %9s %8s %8s  %s" % (p.split("/")[-1], "-", "-", "-", "0.0%", "EMPTY"))
        bad += 1
        continue
    ys, xs = np.where(mask)
    x0, x1, y0, y1 = int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())
    dx = (x0 + x1) / 2 - W / 2
    dy = (y0 + y1) / 2 - H / 2
    margin = min(x0, W - 1 - x1, y0, H - 1 - y1)
    coverage = 100.0 * mask_visible.sum() / (W * H)
    flags = []
    # The tolerance is given in pixels of a 1080-wide frame; renders are sometimes 2x, so the
    # threshold is scaled. Without this the same asset passes at 1x and fails at 2x (false regression).
    tol_eff = tol * W / 1080.0
    if abs(dx) > tol_eff:
        flags.append("OFFSET_X=%.0f" % dx)
    if tol_y is not None and abs(dy) > tol_y * W / 1080.0:
        flags.append("OFFSET_Y=%.0f" % dy)
    if margin <= 0:
        flags.append("CLIP")
    elif margin < 24:
        flags.append("TOUCH=%d" % margin)
    if coverage < 3:
        flags.append("EMPTY")
    if flags:
        bad += 1
    print("%-46s %9.1f %9.1f %8d %7.1f%%  %s" % (
        p.split("/")[-1], dx, dy, margin, coverage, " ".join(flags) if flags else "OK"))
print("")
print("GEOMETRY: %d of %d files flagged" % (bad, len(files)))
sys.exit(1 if bad else 0)
' "$TOL" "$TOL_Y"
