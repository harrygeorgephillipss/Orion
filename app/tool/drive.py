#!/usr/bin/env python3
"""Drives the installed EPISTO release build on a connected emulator, the way
a person would: finds on-screen elements by their visible text or label,
taps them, types, and takes screenshots.

The e2e build (EPISTO_E2E) writes its accessibility labels and their screen
positions to the log as "EPISTO-SEM" lines (lib/core/e2e_probe.dart); this
reads the latest of them. (uiautomator's own dumps never saw Flutter's
labels on the CI emulator.)

Used by .github/workflows/android.yml. Every step prints what it did; a step
that cannot find its target prints the visible labels and exits non-zero.

    tool/drive.py shot NAME              screenshot, printed as "EPISTO-SHOT NAME <base64>"
    tool/drive.py tap LABEL [SECONDS]    wait for an element whose text or label contains LABEL, tap it
    tool/drive.py field INDEX TEXT       tap the INDEX-th text field (0-based) and type TEXT
    tool/drive.py wait LABEL [SECONDS]   wait until LABEL is on screen
    tool/drive.py back                   press Back
    tool/drive.py hidekb                 hide the keyboard if it is showing
    tool/drive.py scrollto LABEL         scroll down until LABEL is on screen
    tool/drive.py swipe LABEL DX [SHOT]  a finger from LABEL moving sideways DX of the screen's
                                         width (negative: left), slowly; SHOT: a screenshot
                                         taken half way, the finger still down
    tool/drive.py swipeat FX FY DX [SHOT] the same from a point given as fractions of the screen
    tool/drive.py swipefrom LABEL FX DX [SHOT] the same at LABEL's height, FX across the screen
                                         (a message's label covers its whole row)
    tool/drive.py labels                 print every visible label
"""
import base64
import json
import re
import subprocess
import sys
import time

PKG = "app.episto"


def adb(*args: str, binary: bool = False):
    out = subprocess.run(["adb", *args], capture_output=True, timeout=60)
    return out.stdout if binary else out.stdout.decode("utf-8", "replace")


_SIZE = None


def screen():
    """Screen width and height in pixels."""
    global _SIZE
    if _SIZE is None:
        m = re.search(r"(\d+)x(\d+)", adb("shell", "wm", "size"))
        _SIZE = (int(m.group(1)), int(m.group(2))) if m else (1080, 2400)
    return _SIZE


def on_screen(node) -> bool:
    w, h = screen()
    x, y = node[2]
    return 0 < x < w and 0 < y < h


def dump():
    """Returns [(label, kind, (cx, cy), bounds)] from the app's latest report."""
    for _ in range(3):
        out = adb("logcat", "-d", "-v", "raw", "-s", "flutter:I")
        reports = {}
        for line in out.splitlines():
            line = line.strip()
            if not line.startswith("EPISTO-SEM "):
                continue
            parts = line.split(" ", 4)
            if len(parts) < 4:
                continue
            _, report, index, count = parts[:4]
            chunk = parts[4] if len(parts) > 4 else ""
            r = reports.setdefault(report, {"count": int(count), "parts": {}})
            r["parts"][int(index)] = chunk
        complete = sorted((k for k, r in reports.items() if len(r["parts"]) == r["count"]), key=int, reverse=True)
        # The newest report that reads back whole (a cut line spoils a report).
        for key in complete:
            r = reports[key]
            data = "".join(r["parts"][i] for i in range(r["count"]))
            try:
                items = json.loads(base64.b64decode(data, validate=True))
            except ValueError:
                continue
            nodes = []
            for label, x1, y1, x2, y2, field in items:
                if x2 <= x1 or y2 <= y1:
                    continue
                kind = "EditText" if field else ""
                nodes.append((label, kind, ((x1 + x2) // 2, (y1 + y2) // 2), (x1, y1, x2, y2)))
            return nodes
        time.sleep(0.7)
    return []


def in_front() -> str:
    """'' when EPISTO is the app on screen, otherwise what is."""
    out = adb("shell", "dumpsys", "window")
    m = re.search(r"mCurrentFocus=.*", out)
    focus = m.group(0) if m else ""
    return "" if PKG in focus else (focus or "unknown")


def find(label: str, seconds: float):
    deadline = time.time() + seconds
    want = label.lower()
    nodes = []
    while time.time() < deadline:
        # Labels are EPISTO's own: when another app is in front they are stale.
        other = in_front()
        if other:
            nodes = []
            print(f"EPISTO is not in front ({other.strip()})")
            time.sleep(1)
            continue
        nodes = dump()
        visible = [n for n in nodes if on_screen(n)]
        exact = [n for n in visible if n[0].strip().lower() == want]
        # A short label ("2" on the PIN pad) must match exactly: "2" is in "12:20" too.
        hits = exact or ([] if len(want) <= 2 else [n for n in visible if want in n[0].lower()])
        if hits:
            # Exact matches first ("Allow" is not "Don't allow"); among the
            # rest the smallest element is the control itself.
            hits.sort(key=lambda n: (n[3][2] - n[3][0]) * (n[3][3] - n[3][1]))
            return hits[0], nodes
        time.sleep(1)
    return None, nodes


def settled(label: str, hit):
    """Waits until the element stops moving (a screen sliding in, a list
    settling), so a tap lands where the element is rather than where it was."""
    for _ in range(4):
        time.sleep(0.7)
        again, _ = find(label, 2)
        if again is None:
            return hit
        if again[3] == hit[3]:
            return again
        hit = again
    return hit


def same_screen(a, b) -> bool:
    """True when two reports show (nearly) the same labels: nothing happened."""
    la = {n[0] for n in a if n[0]}
    lb = {n[0] for n in b if n[0]}
    if not la or not lb:
        return False
    return len(la & lb) / len(la | lb) >= 0.8


def show_labels(nodes) -> None:
    seen = [n[0] for n in nodes if n[0]]
    print("Visible labels: " + (" | ".join(seen[:80]) if seen else "(none: is the app in front?)"))
    if not seen:
        print("(no EPISTO-SEM report in the log: is this the e2e build, and is it in front?)")


def shot(name: str) -> None:
    png = adb("exec-out", "screencap", "-p", binary=True)
    with open(f"{name}.png", "wb") as f:
        f.write(png)
    # "rel-": taken from the release build, apart from the integration tests' shots.
    print(f"EPISTO-SHOT rel-{name} {base64.b64encode(png).decode()}")


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    state = subprocess.run(["adb", "get-state"], capture_output=True, timeout=20).stdout.decode().strip()
    if state != "device":
        print(f"The emulator is not connected ({state or 'no device'})")
        return 3
    cmd, rest = sys.argv[1], sys.argv[2:]
    if cmd == "shot":
        shot(rest[0])
        return 0
    if cmd in ("tap", "wait"):
        label = rest[0]
        seconds = float(rest[1]) if len(rest) > 1 else 15
        hit, nodes = find(label, seconds)
        if hit is None:
            print(f"Not found: {label!r}")
            show_labels(nodes)
            return 1
        if cmd == "tap":
            hit = settled(label, hit)
            x, y = hit[2]
            adb("shell", "input", "tap", str(x), str(y))
            print(f"Tapped {hit[0]!r} at {x},{y}")
            time.sleep(1.2)
        else:
            print(f"On screen: {hit[0]!r}")
        return 0
    if cmd == "tapuntil":
        # Taps LABEL, then waits for EXPECT. Only when the screen is still
        # the same as before the tap (the emulator dropped it) does it tap again.
        label, expect = rest[0], rest[1]
        seconds = float(rest[2]) if len(rest) > 2 else 15
        nodes = []
        for attempt in range(3):
            hit, nodes = find(label, seconds)
            if hit is None:
                print(f"Not found: {label!r}")
                show_labels(nodes)
                return 1
            hit = settled(label, hit)
            before = dump()
            x, y = hit[2]
            adb("shell", "input", "tap", str(x), str(y))
            print(f"Tapped {hit[0]!r} at {x},{y}")
            got, nodes = find(expect, 10)
            if got is not None:
                print(f"On screen: {got[0]!r}")
                time.sleep(0.8)
                return 0
            if not same_screen(before, dump()):
                break
            print(f"The screen did not change: tapping {label!r} again")
        print(f"Not found after tapping {label!r}: {expect!r}")
        show_labels(nodes)
        return 1
    if cmd == "field":
        index, text = int(rest[0]), rest[1]
        deadline = time.time() + 15
        fields = []
        nodes = []
        while time.time() < deadline:
            nodes = dump()
            fields = [n for n in nodes if n[1].endswith("EditText")]
            if len(fields) > index:
                break
            time.sleep(1)
        if len(fields) <= index:
            print(f"Text field {index} not found ({len(fields)} on screen)")
            show_labels(nodes)
            return 1
        x, y = fields[index][2]
        adb("shell", "input", "tap", str(x), str(y))
        time.sleep(0.6)
        adb("shell", "input", "text", text.replace(" ", "%s"))
        print(f"Typed {text!r} into field {index}")
        time.sleep(0.8)
        return 0
    if cmd == "back":
        adb("shell", "input", "keyevent", "KEYCODE_BACK")
        time.sleep(1)
        return 0
    if cmd == "hidekb":
        if "mInputShown=true" in adb("shell", "dumpsys", "input_method"):
            adb("shell", "input", "keyevent", "KEYCODE_BACK")
            time.sleep(0.8)
            print("Keyboard hidden")
        return 0
    if cmd == "scrollto":
        label = rest[0]
        w, h = screen()
        for _ in range(10):
            hit, nodes = find(label, 2)
            if hit is not None and hit[2][1] < h * 0.85:
                print(f"Scrolled to {hit[0]!r}")
                return 0
            adb("shell", "input", "swipe", str(w // 2), str(int(h * 0.75)), str(w // 2), str(int(h * 0.35)), "300")
            time.sleep(0.8)
        print(f"Not found while scrolling: {label!r}")
        show_labels(dump())
        return 1
    if cmd in ("swipe", "swipeat", "swipefrom"):
        w, h = screen()
        fx = None
        if cmd == "swipefrom":
            fx = float(rest[1])
            rest = [rest[0]] + rest[2:]
        if cmd == "swipeat":
            x, y = int(float(rest[0]) * w), int(float(rest[1]) * h)
            frac = float(rest[2])
            name = rest[3] if len(rest) > 3 else None
            what = f"{rest[0]},{rest[1]} of the screen"
        else:
            label, frac = rest[0], float(rest[1])
            name = rest[2] if len(rest) > 2 else None
            hit, nodes = find(label, 15)
            if hit is None:
                print(f"Not found: {label!r}")
                show_labels(nodes)
                return 1
            hit = settled(label, hit)
            x, y = hit[2]
            if fx is not None:
                x = int(fx * w)
            what = repr(hit[0])
        to = max(1, min(w - 1, int(x + frac * w)))
        # One slow, steady swipe (1.6 s): the screenshot catches it part way.
        p = subprocess.Popen(["adb", "shell", "input", "swipe", str(x), str(y), str(to), str(y), "1600"])
        if name:
            time.sleep(1.0)
            shot(name)
        p.wait(timeout=30)
        print(f"Swiped from {what} at {x},{y} to {to},{y}")
        time.sleep(1.2)
        return 0
    if cmd == "labels":
        show_labels(dump())
        return 0
    print(f"Unknown command {cmd}")
    return 2


if __name__ == "__main__":
    sys.exit(main())
