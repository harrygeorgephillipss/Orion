#!/usr/bin/env python3
"""Drives the installed EPISTO release build on a connected emulator, the way
a person would: finds on-screen elements by their visible text or label
(through the accessibility tree that Flutter exposes), taps them, types, and
takes screenshots.

Used by .github/workflows/android.yml. Every step prints what it did; a step
that cannot find its target prints the visible labels and exits non-zero.

    tool/drive.py shot NAME              screenshot, printed as "EPISTO-SHOT NAME <base64>"
    tool/drive.py tap LABEL [SECONDS]    wait for an element whose text or label contains LABEL, tap it
    tool/drive.py field INDEX TEXT       tap the INDEX-th text field (0-based) and type TEXT
    tool/drive.py wait LABEL [SECONDS]   wait until LABEL is on screen
    tool/drive.py back                   press Back
    tool/drive.py labels                 print every visible label
"""
import base64
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

PKG = "app.episto"


def adb(*args: str, binary: bool = False):
    out = subprocess.run(["adb", *args], capture_output=True, timeout=60)
    return out.stdout if binary else out.stdout.decode("utf-8", "replace")


def dump():
    """Returns [(label, class, (cx, cy), bounds)] for every node on screen."""
    for _ in range(3):
        adb("shell", "uiautomator", "dump", "/sdcard/epx.xml")
        raw = adb("shell", "cat", "/sdcard/epx.xml")
        start = raw.find("<?xml")
        if start < 0:
            time.sleep(0.5)
            continue
        try:
            root = ET.fromstring(raw[start:].strip())
        except ET.ParseError:
            time.sleep(0.5)
            continue
        nodes = []
        for n in root.iter("node"):
            label = " ".join(x for x in (n.get("text") or "", n.get("content-desc") or "") if x).strip()
            m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", n.get("bounds") or "")
            if not m:
                continue
            x1, y1, x2, y2 = map(int, m.groups())
            if x2 <= x1 or y2 <= y1:
                continue
            nodes.append((label, n.get("class") or "", ((x1 + x2) // 2, (y1 + y2) // 2), (x1, y1, x2, y2)))
        return nodes
    return []


def find(label: str, seconds: float):
    deadline = time.time() + seconds
    want = label.lower()
    nodes = []
    while time.time() < deadline:
        nodes = dump()
        exact = [n for n in nodes if n[0].strip().lower() == want]
        hits = exact or [n for n in nodes if want in n[0].lower()]
        if hits:
            # Exact matches first ("Allow" is not "Don't allow"); among the
            # rest the smallest element is the control itself.
            hits.sort(key=lambda n: (n[3][2] - n[3][0]) * (n[3][3] - n[3][1]))
            return hits[0], nodes
        time.sleep(1)
    return None, nodes


def show_labels(nodes) -> None:
    seen = [n[0] for n in nodes if n[0]]
    print("Visible labels: " + (" | ".join(seen[:80]) if seen else "(none: is the app in front?)"))


def shot(name: str) -> None:
    png = adb("exec-out", "screencap", "-p", binary=True)
    with open(f"{name}.png", "wb") as f:
        f.write(png)
    print(f"EPISTO-SHOT {name} {base64.b64encode(png).decode()}")


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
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
            x, y = hit[2]
            adb("shell", "input", "tap", str(x), str(y))
            print(f"Tapped {hit[0]!r} at {x},{y}")
            time.sleep(1.2)
        else:
            print(f"On screen: {hit[0]!r}")
        return 0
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
    if cmd == "labels":
        show_labels(dump())
        return 0
    print(f"Unknown command {cmd}")
    return 2


if __name__ == "__main__":
    sys.exit(main())
