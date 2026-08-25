#!/usr/bin/env python3
"""Generate the fixture set the test suite runs against.

Fixtures are generated rather than committed, so the repository stays text-only and every
fixture's construction is readable. Each check gets a POSITIVE case (the defect is present and
must be detected) and a NEGATIVE CONTROL (a clean render that must stay quiet). A check that
only ever sees defects cannot tell you it still passes clean material.

Usage: make_fixtures.py <output_dir>
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

W, H = 540, 960  # half-size frame; the geometry tolerance scales with width, so this is faithful


def rgba(w=W, h=H):
    return Image.new("RGBA", (w, h), (0, 0, 0, 0))


def centered_card(im, dx=0, dy=0, size=200, fill=(240, 240, 240, 255)):
    d = ImageDraw.Draw(im)
    cx, cy = W // 2 + dx, H // 2 + dy
    d.rounded_rectangle(
        [cx - size // 2, cy - size // 2, cx + size // 2, cy + size // 2], radius=24, fill=fill
    )
    return im


def with_halo(im, size=200):
    """A dark semi-transparent fringe around the opaque card, i.e. a shadow that survived
    compositing into the alpha channel. This is the defect halo-metric.py looks for."""
    shadow = rgba()
    d = ImageDraw.Draw(shadow)
    cx, cy = W // 2, H // 2
    pad = 18
    d.rounded_rectangle(
        [cx - size // 2 - pad, cy - size // 2 - pad, cx + size // 2 + pad, cy + size // 2 + pad],
        radius=36, fill=(0, 0, 0, 170),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(12))
    return Image.alpha_composite(shadow, im)


def frame(bar=True, dark_object=False):
    """An exported frame in RGB. bar=True paints the persistent lower third.

    dark_object paints a dark region that extends well ABOVE where the bar would sit, without
    painting the bar itself. That is the case which made an earlier version of layer-present.sh
    return a false pass: the bottom strip is dark, so the mean-luma test is satisfied, but the
    layer is not there. It is distinguishable from a real bar only by the contrast against the
    strip above, which here is absent by construction."""
    im = Image.new("RGB", (W, H), (215, 215, 215))
    d = ImageDraw.Draw(im)
    if dark_object:
        d.rectangle([0, int(H * 0.70), W, H], fill=(18, 18, 18))
    if bar:
        d.rectangle([0, int(H * 0.88), W, H], fill=(16, 16, 16))
    return im


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for sub in ("frames_ok", "frames_missing", "frames_ambiguous"):
        os.makedirs(os.path.join(out, sub), exist_ok=True)

    # geometry: negative control, then two defects
    centered_card(rgba()).save(os.path.join(out, "geo_centered.png"))
    centered_card(rgba(), dx=-100).save(os.path.join(out, "geo_offset.png"))
    centered_card(rgba(), dy=-260).save(os.path.join(out, "geo_offset_y.png"))
    centered_card(rgba(), size=560).save(os.path.join(out, "geo_clipped.png"))

    # halo: a clean/shadowed pair built from the same card
    clean = centered_card(rgba())
    clean.save(os.path.join(out, "halo_clean.png"))
    with_halo(centered_card(rgba())).save(os.path.join(out, "halo_shadowed.png"))
    # fully opaque: no transparent background, so the halo probe has nowhere to look. It must
    # report BLIND, which is a different result from "measured, found nothing".
    Image.new("RGBA", (W, H), (200, 200, 200, 255)).save(os.path.join(out, "halo_opaque.png"))

    # layer presence: bar on every frame, bar missing, and the ambiguous case
    for i in range(3):
        frame(bar=True).save(os.path.join(out, "frames_ok", "f_%04d.png" % i))
    for i in range(3):
        frame(bar=(i != 1)).save(os.path.join(out, "frames_missing", "f_%04d.png" % i))
    for i in range(2):
        frame(bar=False, dark_object=True).save(
            os.path.join(out, "frames_ambiguous", "f_%04d.png" % i)
        )

    # a frame-driven template for the renderer
    with open(os.path.join(out, "template.html"), "w") as f:
        f.write(
            '<!doctype html><meta charset="utf-8">\n'
            "<style>html,body{margin:0;background:transparent}\n"
            "#b{position:absolute;top:380px;width:120px;height:120px;"
            "background:#e33;border-radius:16px}</style>\n"
            '<div id="b"></div>\n'
            "<script>\n"
            "const t = parseFloat(new URLSearchParams(location.search).get('t') || '0');\n"
            "document.getElementById('b').style.left = (60 + t * 300) + 'px';\n"
            "</script>\n"
        )
    print("fixtures written to", out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
