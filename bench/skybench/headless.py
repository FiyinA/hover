"""Hover on SkyBench, without a screen: the loop of the night bench (Hover's prompt, tools and guards) fills the form in
headless Chrome, while SkyBench's own runner keeps the clock and grades what was saved.

usage: headless.py --model holo4-27b [--url http://127.0.0.1:8080/v1] [--seeds 2,4,5] [--limit 600] [--out DIR]
"""

import argparse
import json
import multiprocessing as mp
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ap = argparse.ArgumentParser()
ap.add_argument("--model", required=True)
ap.add_argument("--url", help="an OpenAI-compatible server; the H Models API without it")
ap.add_argument("--seeds", default="2,4,5")
ap.add_argument("--challenge", default="job-application")
ap.add_argument("--limit", type=int, help="seconds, for practice only")
ap.add_argument("--out", type=Path, default=HERE / "out")
ap.add_argument("--skybench", type=Path, default=os.environ.get("SKYBENCH"), help="a checkout of SkyBench")
opts = ap.parse_args()
if not opts.skybench:
    ap.error("--skybench or SKYBENCH: the path of a checkout of https://github.com/0xtigerclaw/skybench")

os.environ["HP_MODEL"] = opts.model
if opts.url:
    os.environ["HP_BASE_URL"] = opts.url
# As in the app: it reasons at every step but the first, and keeps the text of the screens it left.
os.environ.setdefault("HP_THINK", "task")
os.environ.setdefault("HP_MEMORY", "ref")
sys.path.insert(0, str(HERE.parent / "night"))
import night  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402


def done(page, task, rec, ep, final=False):
    """SkyBench covers the page once the draft is saved or the time is up."""
    try:
        rec["success"] = page.evaluate("() => document.documentElement.innerText.includes('Run finished')")
    except Exception:
        return False
    return rec["success"]


night.done = done


def version():
    script = (HERE.parents[1] / "scripts/build.sh").read_text()
    commit = subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=HERE, capture_output=True, text=True).stdout
    return re.search(r"CFBundleShortVersionString</key><string>([\d.]+)", script)[1] + "+" + commit.strip()


def attempt(seed):
    info = json.loads((opts.skybench / "challenges" / opts.challenge / "challenge.json").read_text())
    limit = opts.limit or info["limit_seconds"]
    where = ["--where", "offline", "--billing", "local"] if opts.url else ["--where", "cloud", "--billing", "api"]
    command = [sys.executable, "-u", "skybench.py", "run", "--no-open", "--challenge", opts.challenge, "--seed", seed]
    command += ["--agent", "hover-headless", "--agent-version", version(), "--model", opts.model, *where]
    # SkyBench starts the clock when the page is open. The agent is this script, so its command only waits.
    command += [
        "--helped",
        "0",
        "--limit",
        str(limit),
        "--out",
        str(opts.out.resolve()),
        "--cmd",
        f"sleep {limit + 60}",
    ]
    runner = subprocess.Popen(command, cwd=opts.skybench, stdout=subprocess.PIPE, text=True)
    url = next(m[1] for line in runner.stdout if (m := re.search(r"Page: (\S+)", line)))
    task = {"id": f"skybench/{seed}", "kind": "page", "url": url, "instruction": info["prompt"], "timeout": limit}
    with sync_playwright() as pw:
        rec = night.run(pw, task, 0, {}, 0, mp.Value("i", 1000))
    time.sleep(1.5)
    if runner.poll() is None:  # Hover stopped without saving
        runner.send_signal(signal.SIGINT)
    text = runner.communicate()[0]
    rec["graded"] = text
    name = f"trace-{opts.model.replace('/', '_')}-{seed}-{int(time.time())}.json"
    (opts.out / name).write_text(json.dumps(rec, indent=1, default=str))
    steps = sorted(rec["decision_ms"]) or [0]
    verdict = re.search(r"(PASS|FAIL) .*", text)
    wrong = ", ".join(re.findall(r"wrong (\w+)", text)) or "none"
    print(
        f"seed {seed}: {verdict[0] if verdict else text} · {len(rec['decision_ms'])} steps, median {steps[len(steps) // 2]} ms"
        f" · wrong: {wrong}" + (f" · {rec['error']}" if rec["error"] else ""),
        flush=True,
    )


opts.out.mkdir(parents=True, exist_ok=True)
for seed in opts.seeds.split(","):
    attempt(seed)
