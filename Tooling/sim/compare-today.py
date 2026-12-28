#!/usr/bin/env python3
"""Compares what `today-pressed` wrote for two builds: `compare-today.py <artifacts> <artifacts>`.

A fling can come to rest elsewhere in the same build, which moves everything on screen by one amount. So
each step says that common amount and, against it, every text that moved by another one or has another box.
"""
import json
import statistics
import sys
from pathlib import Path


def texts(path: Path) -> dict[str, dict]:
    """The texts of a step by their words; words that are on screen twice name nothing."""
    found = json.loads(path.read_text())["texts"]
    words = [text["label"] for text in found]
    return {text["label"]: text for text in found if words.count(text["label"]) == 1}


def main() -> int:
    one, other = (Path(argument) for argument in sys.argv[1:3])
    steps = sorted(one.glob("today-*.json"), key=lambda path: int(path.stem.split("-")[1]))
    if not steps:
        sys.exit(f"no today-*.json in {one}")
    differing = 0
    for step in steps:
        before, after = texts(step), texts(other / step.name)
        common = before.keys() & after.keys()
        if not common:
            print(f"{step.stem}: nothing in common")
            differing += 1
            continue
        offset = statistics.median(after[words]["y"] - before[words]["y"] for words in common)
        odd = [
            words
            for words in common
            if abs(after[words]["y"] - before[words]["y"] - offset) > 1
            or any(abs(after[words][key] - before[words][key]) > 1 for key in ("x", "w", "h"))
        ]
        differing += bool(odd)
        print(f"{step.stem}: {len(common)} texts in both, all moved by {offset:g}, otherwise different: {odd}")
    return 1 if differing else 0


if __name__ == "__main__":
    sys.exit(main())
