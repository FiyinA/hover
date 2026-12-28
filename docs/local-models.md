# Models on this Mac

[Hover](../README.md) · [Models and your own server](models.md) · [Speech on this Mac](speech.md#on-this-mac) · [Benchmarks](development.md#benchmark)

Which model to run on [your own server](models.md#your-own-server) when that server is the Mac itself, with nothing sent anywhere.

**Holo 4 27B, compressed to 11 GB, is the one to use.** It is the only model we tried that fills a form without a mistake. It is slow:
about 25 seconds a step on a MacBook Pro with an M5, where H's servers take under 2. It needs a Mac with 32 GB of memory.
The smaller models are faster, and none of them finished the task correctly.

## Run it

It takes 12.1 GB to download, with [llama.cpp](https://github.com/ggml-org/llama.cpp) (`brew install llama.cpp`):

```bash
mkdir -p ~/models/holo4 && cd ~/models/holo4
curl -LO https://huggingface.co/mradermacher/Holo4-27B-i1-GGUF/resolve/main/Holo4-27B.i1-IQ3_XXS.gguf
curl -LO https://huggingface.co/Hcompany/Holo4-27B-GGUF/resolve/main/mmproj.f16.gguf
llama-server -m Holo4-27B.i1-IQ3_XXS.gguf --mmproj mmproj.f16.gguf --alias holo4-27b \
  --host 127.0.0.1 --port 8080 -c 32768 -np 1 -ngl 999 --jinja \
  --checkpoint-min-step 256 --image-max-tokens 400 --reasoning-budget 150
```

Then, in **Hover → Settings… → Model & Voice**, choose **Your own server** and type `127.0.0.1:8080`.

The first file is a compressed copy made by a third party from [H's model](https://huggingface.co/Hcompany/Holo4-27B); the second one,
which reads the pictures, comes from H. The licence of Holo 4 27B is CC BY-NC 4.0: no commercial use.

What the options are for:

| Option | Without it |
| --- | --- |
| `--checkpoint-min-step 256` | Holo 4 cannot go back a few words in what it has read: the server would read the whole task again at each step |
| `--image-max-tokens 400` | A screenshot takes 1,350 tokens, or 10 seconds to read. With 400, Holo still hit all 27 targets of the test below |
| `--reasoning-budget 150` | Holo thinks longer than a form needs. With no reasoning at all, it gets sums wrong (the years of work in a CV) |
| `-np 1` | The server gets ready for several conversations at once. Hover has one |

## What we measured

On 28 December 2026, on a MacBook Pro with an M5 (10 GPU cores) and 32 GB, llama.cpp 1.2.0, a context of 32,768 tokens.

- **Aim**: 27 buttons and fields to click on three screenshots of 1280 × 800, some of them 21 px high, without reasoning.
- **Form**: a job application of 15 fields to fill from a CV, with [SkyBench](https://github.com/0xtigerclaw/skybench). One wrong field and
  it is a failure. Hover's own code takes the decisions, and a Chrome without a window carries them out.

| Model | File | Memory of the server | Aim | Form | Time | What went wrong |
| --- | --- | --- | --- | --- | --- | --- |
| **Holo 4 27B**, `IQ3_XXS` | 11.2 GB | 15 to 19 GB | 27 of 27 | **3 of 3** | 8 min 28 s, 10 min 4 s, 13 min 30 s | Nothing, with the options above |
| Holo 4 27B, `IQ2_M` | 10.0 GB | 17 GB | 24 of 27 | 1 of 1 | 12 min 5 s | Nothing, but it clicks each field before it writes there: 34 steps instead of 25 |
| Gemma 4 26B-A4B, QAT `Q4_K_XL` | 14.2 GB | 14 to 21 GB | 27 of 27 | 0 of 4 | 35 s to 14 min | Saves with the last two questions unanswered, each time |
| Gemma 4 12B, QAT `Q4_K_XL` | 6.7 GB | 12 to 17 GB | 25 of 27 | 0 of 5 | 1 min 38 s to 18 min | Never scrolls to the end of the form and says it is done, or repeats the same two steps |
| Inkling 2 Mini, `UD-IQ3_XXS` | 11.7 GB | 14 GB | 14 of 27 | 0 of 1 | Stopped at 15 min | Half of its clicks miss, and nothing was saved |
| Ministral 3 14B, `Q4_K_M` | 8.2 GB | 17 GB | 0 of 27 | 0 of 1 | 4 min 9 s | Misses the tab of the form, and never opens it |
| *Holo 4 27B on H's servers* | | | | *3 of 3* | *35 to 39 s* | *Nothing* |

How far to trust it:

- One to five forms per model tell which models cannot do the task, not how two good ones compare. We changed the settings of the models
  between two tries (size of the pictures, reasoning), to give each its best chance. Gemma 4 26B-A4B hits 27 targets with pictures of
  1,120 tokens, and 24 with 280.
- The 3 of 3 of Holo 4 27B are with the options above. Before we settled on them, 4 tries of 8 failed: three with the years of work wrong,
  with little or no reasoning, and one cut at 10 minutes.
- SkyBench gives 10 minutes, and only one of these three forms fits. We let the local models go on longer, to know how long they need, and
  we tried settings on the same forms: these are not SkyBench scores.
- It is a form in a web page. Other apps, long tasks and voice were not tested with these models.
- The Mac did nothing else meanwhile, or nearly so. Hover ran with changes that were still
  [open pull requests](https://github.com/hcompai/hover/pulls) that day, some of which are for local servers.
- We did not try a Mac with 24 GB.
- Qwen 4 is not in the table: it only exists with 35B parameters, and its smallest file is 22 GB, twice that of Holo. We did not try the older Qwen.

Holo 4 27B reads about 130 tokens a second there, and writes about 10. Of the 25 seconds of a step, 8 go to reading the new screen, and 15
to thinking and writing the action. A task of 25 steps takes about 10 minutes.

## Try another model

The model must read images and call tools. Start its server, then, with the setup of [the SkyBench guide](../bench/skybench/README.md):

```bash
bench/general/live.sh --build-only
bench/skybench/run.sh --model NAME --url http://127.0.0.1:8080/v1 --seeds 1 --limit 1200
```

Seed 1 is for practice. `--no-thinking` runs it without reasoning. The traces in `bench/skybench/out/` say what it clicked at each step.
