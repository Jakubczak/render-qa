#!/bin/bash
# layer-present.sh - deterministic check that a persistent layer (lower third, grid, watermark)
# is actually present on every exported frame, instead of eyeballing a couple of stills.
#
# Usage: layer-present.sh <frames_dir> <region: x,y,w,h in %> [threshold=90] [mode: dark|bright] [margin=15]
#   region: percentages of the frame, e.g. "0,88,100,12" = bottom strip (a lower third)
#   mode dark (default): the layer is DARK -> mean luma of the region > threshold = layer MISSING
#   mode bright:         the layer is BRIGHT (watermark/grid) -> mean < threshold = MISSING
#
# Output: frame count plus a per-frame list of VIOLATION / INCONCLUSIVE.
# Exit: 0 = complete, 1 = violations, 2 = no frames, 3 = measurement inconclusive (see below).
#
# INCONCLUSIVE, and why it exists: the mean luma of a region on its own does NOT distinguish
# "the layer is there" from "something dark happens to sit under that region". A measured case:
# the region landed on a dark torso in an export WITHOUT the layer and the check returned zero
# violations, i.e. a false pass. The control: we also measure the mean of an ADJACENT strip (same
# size, shifted by its own height outside the region; for a bottom bar, the strip just above it).
# If |mean_region - mean_neighbour| < margin, the frame gets INCONCLUSIVE rather than PASS.
#
# WHAT THIS DOES NOT DO: exit code 3 is NOT a violation detection. A frame without the layer whose
# bottom strip is dark for some other reason gets 3, not 1. That is deliberate: the two measurements
# cannot tell those cases apart, so the probe says "I don't know" instead of guessing. For the
# caller: exit 3 requires a human to look, and must never be treated as a pass.
#
# The margin default of 15 is PROVISIONAL, not calibrated against a reference pair. It is set
# conservatively low, so the probe errs toward "I don't know" rather than toward "PASS". Calibrating
# it properly needs a pair of reference frames (with and without the layer) from your own pipeline.
set -euo pipefail
DIR="${1:?frames_dir required}"
REGION="${2:?region x,y,w,h in %% required}"
THRESHOLD="${3:-90}"
MODE="${4:-dark}"
MARGIN="${5:-15}"
python3 - "$DIR" "$REGION" "$THRESHOLD" "$MODE" "$MARGIN" <<'PY'
import sys, os
from PIL import Image, ImageStat
d, region, threshold, mode = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4]
margin = float(sys.argv[5])
x, y, w, h = [float(v) for v in region.split(',')]
bad = []
unclear = []
n = 0

def avg_box(im, W, H, bx, by, bw, bh):
    box = (int(W*bx/100), int(H*by/100), int(W*(bx+bw)/100), int(H*(by+bh)/100))
    return ImageStat.Stat(im.crop(box)).mean[0]

for f in sorted(os.listdir(d)):
    if not f.lower().endswith(('.jpg', '.jpeg', '.png')):
        continue
    n += 1
    im = Image.open(os.path.join(d, f)).convert('L')
    W, H = im.size
    avg = avg_box(im, W, H, x, y, w, h)
    missing = (avg > threshold) if mode == 'dark' else (avg < threshold)
    if missing:
        bad.append((f, round(avg, 1)))
        continue
    # A PASS requires contrast against the adjacent strip: without it, "the layer is present" and
    # "something of the same brightness sits under the region" look identical.
    ny = y - h if y - h >= 0 else y + h
    if ny + h > 100:
        unclear.append((f, round(avg, 1), None))
        continue
    neighbour = avg_box(im, W, H, x, ny, w, h)
    if abs(avg - neighbour) < margin:
        unclear.append((f, round(avg, 1), round(neighbour, 1)))

if n == 0:
    print("NO frames (.jpg/.png) in directory", file=sys.stderr)
    sys.exit(2)
print(f"Frames: {n}, violations: {len(bad)}, inconclusive: {len(unclear)} "
      f"(threshold {threshold}, mode {mode}, region {region}, margin {margin})")
for f, a in bad:
    print(f"VIOLATION {f} avg={a}")
for f, a, s in unclear:
    if s is None:
        print(f"INCONCLUSIVE {f} avg={a} (adjacent strip outside the frame)")
    else:
        print(f"INCONCLUSIVE {f} avg={a} neighbour={s} (contrast < {margin})")
if bad:
    sys.exit(1)
sys.exit(3 if unclear else 0)
PY
