# SkyBench

[SkyBench](https://github.com/0xtigerclaw/skybench) gives an agent a made-up CV and a job application of 15 fields. One wrong
field, or a draft not saved within 10 minutes, and the attempt fails. Its own runner keeps the clock and grades what was
saved; the scripts here only bring Hover to it. Official runs use seeds 2, 4 and 5, once each, failures included. Seed 1 is
for practice.

```bash
git clone https://github.com/0xtigerclaw/skybench.git ../skybench
export SKYBENCH=$PWD/../skybench
```

## Without a screen

```bash
bench/skybench/run.sh --model holo4-27b                                      # H Models API, with the key in .env.holo
bench/skybench/run.sh --model holo4-27b --europe                             # the same, from the server in Europe
bench/skybench/run.sh --model holo4-27b --url http://127.0.0.1:8080/v1       # your own server
```

It needs Google Chrome, `uv` and the bridge of the [general bench](../general/README.md) (`bench/general/live.sh --build-only`).
The decisions come from Hover's own code: its prompt, tools, reasoning, OCR and memory of earlier screens. Headless Chrome
carries them out. Results, traces and the last screen go to `bench/skybench/out/`.

Use it to compare models or settings with each other. It is not a score of Hover: there is no real pointer, no Safari and no
other window, the menus of the page open in place, and the guards the app runs around its clicks are not there.

## The real app

```bash
HOVER_PREVIEW=1 scripts/build.sh                  # then open it once and finish its setup
bench/skybench/screen.sh holo4-27b-hover          # hands off: Hover uses the pointer
```

This is the run to compare with the Mac table of SkyBench, which uses Safari too. Close your windows first: Hover sees the
whole screen, and clicks what it sees. Answer the macOS permission requests before you start, so that none opens over the page.
