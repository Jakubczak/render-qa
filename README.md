# render-qa

Deterministic quality checks for automated graphics and video rendering. Four small command-line
tools that answer questions about a rendered frame with a number instead of an opinion.

If you generate images or short-form video from HTML templates, you eventually hit the same wall:
the render *looks* fine. Then one export ships with the lower third missing, another with the logo
2% off-axis, another with a CSS shadow baked into the alpha channel. Eyeballing a preview does not
catch these, and it does not scale past a handful of files.

These tools measure instead. Each one is a single file, has a documented threshold, and exits with
a code you can put in a build.

## The tools

| Tool | Question it answers |
|------|--------------------|
| `bin/render-anim.sh` | Turn a frame-driven HTML animation into an mp4 or a ProRes 4444 with alpha, reproducibly. |
| `bin/frame-geometry.sh` | Is the asset on-axis, inside the safe area, and does it fill a plausible share of the frame? |
| `bin/layer-present.sh` | Is the persistent layer (lower third, grid, watermark) present on *every* exported frame? |
| `bin/halo-metric.py` | Did a CSS shadow survive compositing as a dark fringe around the opaque shape? |

## Install

No install step. Clone, and make sure the dependencies are on your machine:

```
brew install ffmpeg
pip install pillow numpy scipy
```

`render-anim.sh` also needs Google Chrome. It looks in the default macOS location; override with
`CHROME_BIN=/path/to/chrome`.

Everything is written for macOS (bash 3.2, BSD userland). The Python parts are portable; the shell
parts mostly are, with `stat` as the main portability seam, already handled with a fallback.

## Use

Render a 3-second animation to ProRes with an alpha channel:

```
bin/render-anim.sh template.html out.mov --dur 3 --fps 24 --alpha
```

The template must expose a frame-driven mode: it reads `?t=0..1` from the URL and paints that exact
point of the animation. That is the whole trick. Screen-recording a live animation gives you a
different file every run; asking the page for frame *t* gives you the same bytes every time.

Check the geometry of every PNG in a directory, with a 12-pixel tolerance on the horizontal axis:

```
bin/frame-geometry.sh exports/ 12
```

```
FILE                                            CENTER_X  CENTER_Y   MARGIN COVERAGE  FLAGS
card_01.png                                         -1.8       0.0      146    18.4%  OK
card_02.png                                        -61.0       0.0       84    17.9%  OFFSET_X=-61
card_03.png                                          0.0     -12.0        0    41.2%  CLIP

GEOMETRY: 2 of 3 files flagged
```

Check that a dark lower third occupies the bottom 12% of every exported frame:

```
bin/layer-present.sh frames/ "0,88,100,12" 90 dark
```

Measure the halo on a batch of renders:

```
bin/halo-metric.py exports/*.png
```

## Design notes

The interesting part of these tools is not the measurement. It is the cases where the measurement
is not trustworthy, and what the tool does about them. Three examples, all found by a false result
in production rather than by reasoning:

**A mean is not a presence check.** `layer-present.sh` originally decided "the dark bar is there"
from the mean luma of the bottom strip. It passed an export that had no bar at all, because a dark
torso happened to sit in that strip. The fix is not a better threshold: the two cases are genuinely
indistinguishable from one number. So the tool now measures an adjacent strip too, and when the
contrast between them is too low it returns `INCONCLUSIVE` (exit 3) instead of a pass. A probe that
says "I don't know" is more useful than one that guesses.

**Silence and cleanliness must look different.** `halo-metric.py` returns `BLIND` when the opaque
mask fills the frame, because then there is no transparent background to look for a fringe in. That
is a different result from "measured, found nothing" and it prints differently. An earlier version
collapsed both into "ok", which meant a green result meant two things.

**Thresholds scale with the input.** `frame-geometry.sh` takes its tolerance in pixels of a
1080-wide frame and rescales it by the actual file width. Without that, the same asset passes at 1x
and fails at 2x, and you spend an afternoon chasing a regression that never happened.

Each threshold in the code carries the measurement it came from and the width of the margin it
stands on. The halo threshold in particular is calibrated on injected shadows, sits in a 5.1-point
window, and lets through a quarter of real defects. That is written in the source in those words,
because a threshold whose limits are undocumented gets trusted past its evidence.

## Status

Extracted from a working production pipeline for short-form video, where these checks run on every
export. The thresholds are calibrated for that pipeline's material; recalibrate before relying on
the exact numbers. Issues and pull requests welcome.

## License

MIT, see [LICENSE](LICENSE).
