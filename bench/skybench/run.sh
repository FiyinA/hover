#!/bin/bash
# headless.py with its packages: bench/skybench/run.sh --model holo4-27b (docs in README.md)
exec uv run -q --python 3.12 --with playwright --with pillow python "$(dirname "$0")/headless.py" "$@"
