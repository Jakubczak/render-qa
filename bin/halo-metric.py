#!/usr/bin/env python3
"""halo-metric.py - measure HALO_W, the dark semi-transparent fringe around an opaque shape.

A common defect in HTML-to-PNG rendering: a CSS shadow that was meant to sit behind an element
survives compositing as a dark halo baked into the alpha edge. It is easy to miss by eye and
obvious once you measure it.

HALO_W = the number of pixels with alpha 8..180 AND luminance < 90, lying 2..250 px away from the
alpha > 200 mask, DIVIDED by the perimeter of that mask. Physically: the mean thickness of the dark
semi-transparent band around the opaque shape. Normalising by the perimeter makes the metric robust
to size and shape; two earlier metrics failed precisely for lacking that.

Modes:
  halo-metric.py <png> [<png> ...]         -> print HALO_W per file
  halo-metric.py --pair <clean> <shadowed> -> print both values and whether the threshold separates them

Requires: pillow, numpy, scipy.
"""
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

import os

# CALIBRATION AND ITS LIMITS. The default threshold of 40 comes from a measurement over 24
# synthetic pairs (a clean render and the same render with an injected shadow):
#   threshold  7 -> 14/20 false alarms, 20/20 detected
#   threshold 20 ->  5/20 false alarms, 20/20 detected
#   threshold 40 ->  0/20 false alarms, 15/20 detected   <- chosen
# The choice follows from the probe's role: it WARNS, it does not block, and a warning that fires
# on seven out of ten clean renders gets switched off by a human within a week.
#
# THE MARGIN IS NARROW. "Zero false alarms" rests on a 5.1-point window: the highest clean render
# scored 37.56 and the lowest caught shadow 42.66, with clean renders spread over 0.00-37.56. One
# new template with a legitimate dark plane will overturn that zero without any change in the code.
# The probe also lets through 5 of 20 real shadows.
#
# LIMIT NOT TO LOSE: the shadow in those pairs was INJECTED and strong (box-shadow 24/8 px plus
# drop-shadow 18 px). Threshold 40 is therefore a floor for thick halos, not a measure of
# sensitivity to subtle ones. Tightening it requires pairs with a naturally occurring defect.
# Recalibrate on your own material before relying on the number; override with HALO_THRESHOLD.
THRESHOLD = float(os.environ.get("HALO_THRESHOLD", "40"))


def halo_w(path):
    im = Image.open(path).convert("RGBA")
    a = np.asarray(im).astype(np.int16)
    alpha = a[:, :, 3]
    # BT.601 luminance over the colour channels
    lum = (0.299 * a[:, :, 0] + 0.587 * a[:, :, 1] + 0.114 * a[:, :, 2])

    opaque = alpha > 200
    if not opaque.any():
        return 0.0, 0, 0, 1.0

    # perimeter of the opaque mask: opaque pixels with a neighbour outside the mask
    eroded = ndimage.binary_erosion(opaque, structure=np.ones((3, 3), bool), border_value=0)
    perimeter = int(np.count_nonzero(opaque & ~eroded))
    if perimeter == 0:
        return 0.0, 0, 0, 0.0

    # distance of every pixel from the opaque mask
    dist = ndimage.distance_transform_edt(~opaque)

    candidate = (alpha >= 8) & (alpha <= 180) & (lum < 90) & (dist >= 2) & (dist <= 250)
    n = int(np.count_nonzero(candidate))
    # share of transparent background in the frame: below 1% means the opaque mask fills the image
    # and the probe has nowhere to look for a fringe. That is NOT the same as a clean render with a
    # large background and zero halo.
    background = float(np.count_nonzero(alpha <= 200)) / alpha.size
    return n / perimeter, n, perimeter, background


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 0
    if args[0] == "--pair":
        clean, shadowed = args[1], args[2]
        wc, nc, oc, _tc = halo_w(clean)
        ws, ns, os_, _ts = halo_w(shadowed)
        print(f"CLEAN    {wc:8.2f}  (pixels {nc}, perimeter {oc})  {clean}")
        print(f"SHADOWED {ws:8.2f}  (pixels {ns}, perimeter {os_})  {shadowed}")
        separates = wc < THRESHOLD <= ws
        print(f"THRESHOLD {THRESHOLD}: {'SEPARATES' if separates else 'DOES NOT SEPARATE'}")
        return 0 if separates else 1
    for p in args:
        w, n, o, background = halo_w(p)
        # A transparent background below 1% of the frame (or a zero perimeter) means the opaque mask
        # fills the image and the metric HAS NOWHERE to look for a fringe. Reporting that as "ok"
        # would make a green result mean two different things: silence and cleanliness must look
        # different. An earlier version of this guard tested for "zero candidate pixels", which also
        # fired on a genuinely clean render and so destroyed its own negative control.
        if o == 0 or background < 0.01:
            print(f"{w:8.2f}  BLIND {p}  (no transparent background: the probe cannot measure this class)")
            continue
        flag = "HALO" if w >= THRESHOLD else "ok"
        print(f"{w:8.2f}  {flag:4}  {p}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
