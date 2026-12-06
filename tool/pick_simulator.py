#!/usr/bin/env python3
"""Prints the UDID of an available iPhone simulator (prefers iPhone 16 on iOS 18).

Usage: xcrun simctl list devices available -j | python3 tool/pick_simulator.py
"""
import json
import re
import sys

data = json.load(sys.stdin)
candidates = []
for runtime, devices in data.get("devices", {}).items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in devices:
        if d.get("isAvailable") and d.get("name", "").startswith("iPhone"):
            score = (version[0] == 18, d["name"] == "iPhone 16", version)
            candidates.append((score, d["udid"], d["name"], runtime))

if not candidates:
    sys.exit("No available iPhone simulator found")
candidates.sort(reverse=True)
best = candidates[0]
print(best[1])
print(f"Using {best[2]} ({best[3]})", file=sys.stderr)
