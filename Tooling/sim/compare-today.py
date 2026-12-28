#!/usr/bin/env python3
"""Compares what `today-pressed` wrote for two builds: `compare-today.py <artifacts> <artifacts>`.

A fling can come to rest elsewhere in the same build, which moves everything on screen by one amount. So
each step says that common amount and, against it, every text that moved by another one or has another box.
From the last fling to the turn back that amount has to stay: where it does not, one build kept the reader's
place and the other lost it. A phone turned on its side can reach the end of its list, which is no such loss.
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
    amount = 0.0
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
        if step.stem.split("-")[1] in ("6", "7", "8", "9", "10") and abs(offset - amount) > 2:
            print(f"{step.stem}: the place moved by {offset - amount:g} between the builds, without a fling")
            differing += 1
        amount = offset
        print(f"{step.stem}: {len(common)} texts in both, all moved by {offset:g}, otherwise different: {odd}")
    return 1 if differing else 0


if __name__ == "__main__":
    sys.exit(main())
