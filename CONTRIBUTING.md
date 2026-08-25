# Contributing

Bug reports and pull requests are welcome. The project is small and the bar is specific, so this
page is short.

## Running the tests

```
pip install pillow numpy scipy
brew install ffmpeg          # or: sudo apt-get install ffmpeg
bash tests/run.sh
```

Fixtures are generated, not committed: `tests/make_fixtures.py` builds them into a temporary
directory on every run. Set `SKIP_RENDER=1` to skip the `render-anim` cases if you have no Chrome.

## The rule that matters here

**Every check needs a negative control.** If you add or change a check, the suite must assert both
that it fires on the defect and that it stays quiet on a clean render. A test that only ever sees
the defect cannot tell you the tool still passes good material, and that is exactly how a check
turns into one that always fails, or always passes, without anyone noticing.

This is not theoretical. An early version of the halo guard tested for "zero candidate pixels" as
its blind-input case, which also fired on a genuinely clean render, and so destroyed its own
negative control. It looked fine for months.

## Thresholds

If you change a threshold, the comment above it must say what measurement produced the new value
and how wide the margin is. A threshold without its evidence gets trusted past what it can support.
"Seems better" is not a measurement.

If you cannot measure it, say so in the comment and leave the old value.

## When a measurement cannot decide

Prefer an explicit third state over a guess. `layer-present.sh` returns `INCONCLUSIVE` (exit 3) and
`halo-metric.py` prints `BLIND` because in those cases the input genuinely does not carry the
information the check needs. Silence and cleanliness must look different in the output.

## Style

Shell targets bash 3.2 and BSD userland (macOS ships those), so no `mapfile`, no `${var,,}`, no
GNU-only flags. CI runs the suite on both Linux and macOS. Keep each tool a single file that a
reader can hold in their head.
