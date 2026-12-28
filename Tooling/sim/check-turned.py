#!/usr/bin/env python3
"""Judges what `TurningTests` wrote: `check-turned.py <artifacts>`, one line per fault, exit 1 if there is any.

Turned, the message read is still the one at the top. Turned back, it stands where it stood. A reader at the
end is at the end whatever the list's width or height, and one further up is not moved by the keyboard.
"""
import json
import sys
from pathlib import Path

POINT = 1.0
END = 13.0  # the room under the last row, which the list's own way to the end leaves out
faults: list[str] = []


def judge(ok: bool, what: str, *seen: object) -> None:
    print("ok   " if ok else "FAULT", what, *seen)
    if not ok:
        faults.append(what)


def line(stand: dict) -> str:
    return f"[{stand.get('row')} at {stand.get('offset', 0):.1f}, {stand.get('endDistance', 0):.0f} from the end]"


def answered(what: str, *stands: dict) -> bool:
    ok = all("row" in stand and stand.get("height", 0) > 0 for stand in stands)
    if not ok:
        judge(False, f"{what}: the app did not answer", stands)
    return ok


def same_place(before: dict, after: dict) -> bool:
    asked = after.get("askedOffset")
    return asked is not None and abs(asked - before["offset"]) <= POINT


def place(view: str, seen: dict) -> None:
    what = f"{view}, {seen['name']}"
    turns = [seen[key] for key in ("there", "back", "thereAgain", "backAgain") if key in seen]
    before = seen["before"]
    if not answered(what, before, *turns):
        return
    judge(not before["isFollowing"], f"{what}: begins away from the end")
    judge(abs(before["width"] - turns[0]["width"]) > 50, f"{what}: the list takes another width")
    for index in range(0, len(turns), 2):
        there, back = turns[index], turns[index + 1]
        # A list whose end comes into view cannot scroll on, and shows the message below its top.
        at_end = there["endDistance"] <= POINT and 0 <= there.get("askedOffset", -1) < there["height"]
        # Whole pixels can leave it a hair below the top, with the row above it as the first one.
        at_top = there["row"] == before["row"] or abs(there.get("askedOffset", 99)) <= POINT
        judge(at_top or at_end, f"{what}: turned, the message read is shown", line(before), line(there))
        judge(same_place(before, back), f"{what}: turned back, it is where it was", line(before), line(back))


def end(view: str, seen: dict) -> None:
    what = f"{view}, {seen['name']}"
    stands = [seen[key] for key in ("before", "there", "back", "thereAgain", "backAgain") if key in seen]
    if not answered(what, *stands):
        return
    for stand in stands:
        judge(stand["isFollowing"] and -POINT <= stand["endDistance"] <= END, f"{what}: at the end", line(stand))


def composer(view: str, seen: dict) -> None:
    what = f"{view}, composer, {seen['name']}"
    keys = ("before", "keyboard", "typed", "away")
    stands = [seen[key] for key in keys]
    if not answered(what, *stands):
        return
    before, keyboard, typed, away = stands
    judge(keyboard["height"] < before["height"] - 100, f"{what}: the keyboard takes room")
    judge(typed["height"] < keyboard["height"] - 10 or seen["name"] != "end", f"{what}: the composer grows")
    for key, stand in zip(keys, stands):
        if seen["name"] == "end":
            judge(stand["isFollowing"] and -POINT <= stand["endDistance"] <= END, f"{what}: {key}, at the end", line(stand))
        else:
            judge(same_place(before, {"askedOffset": before["offset"], **stand}), f"{what}: {key}, nothing moves", line(stand))


def onward(view: str, seen: dict) -> None:
    what = f"{view}, read on while turned"
    if answered(what, seen["there"], seen["back"]):
        judge(seen["back"]["row"] == seen["there"]["row"], f"{what}: the message then read is shown", line(seen["there"]), line(seen["back"]))


def steps(seen: dict) -> None:
    what = f"steps, {seen['name']}"
    stands = [(seen[key].get("list") or {}) for key in ("before", "there", "back")]
    if not all("topRow" in stand for stand in stands):
        return judge(False, f"{what}: the app did not answer", stands)
    before, there, back = stands
    seen_as = [(stand["topRow"], round(stand["topOffset"], 1)) for stand in stands]
    judge(before["width"] != there["width"], f"{what}: the list takes another width")
    judge(there["topRow"] == before["topRow"], f"{what}: turned, the step read is shown", seen_as)
    judge(
        back["topRow"] == before["topRow"] and abs(back["topOffset"] - before["topOffset"]) <= POINT,
        f"{what}: turned back, it is where it was", seen_as)


def main() -> int:
    folder = Path(sys.argv[1])
    for view in ("full", "conversation"):
        file = folder / f"turned-{view}.json"
        if not file.exists():
            judge(False, f"{view}: the test wrote nothing")
            continue
        seen = json.loads(file.read_text())
        for reading in seen["places"]:
            place(view, reading)
        for reading in seen["ends"]:
            end(view, reading)
        for reading in seen["composer"]:
            composer(view, reading)
        onward(view, seen["readOnward"])
    file = folder / "turned-steps.json"
    if file.exists():
        for reading in json.loads(file.read_text())["steps"]:
            steps(reading)
    else:
        judge(False, "steps: the test wrote nothing")
    print(f"{len(faults)} faults")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
