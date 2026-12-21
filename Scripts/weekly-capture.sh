#!/usr/bin/env bash
# Called by spectrum-visual-capture.sh after signing/installing the shared app.
set -euo pipefail

python3 - "$1" "$2" "$3" "$4" <<'PY'
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import time
from statistics import median

sys.path.insert(0, "Tests")
from SpectrumCaptureChecks import bitmap

primary, bundle, root, phase = sys.argv[1:]
out = Path(root) / "captures" / "weekly"
out.mkdir(parents=True, exist_ok=True)
app = Path(root) / "SpectrumVisual.app"

def sim(*args, timeout=100, check=True, env=None):
    cmd = ["xcrun", "simctl", *map(str, args)]
    try:
        return subprocess.run(cmd, check=check, timeout=timeout, env=env, text=True,
                              stdout=subprocess.PIPE).stdout.strip()
    except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
        print(f"::error::simctl {args[0]} failed on {args[1]} ({error})", flush=True)
        raise

def verify_exports(directory):
    target = out / "exports"
    target.mkdir(exist_ok=True)
    for skin in ("spectrum", "classic", "liquid"):
        digests = set()
        for index in range(5):
            item = directory / f"{skin}-story-{index}.png"
            data = item.read_bytes()
            assert data[:8] == b"\x89PNG\r\n\x1a\n", item
            assert struct.unpack(">II", data[16:24]) == (1080, 1920), item
            digests.add(hashlib.sha256(data).digest())
            shutil.copyfile(item, target / item.name)
        assert len(digests) == 5, f"Indistinguishable exported scenes in {skin}"
    print("Validated 15 native 1080 x 1920 PNGs", flush=True)

def verify_reveal(folder):
    # The fixture photo has amber rings. Measure their actual position on
    # screen, independently of SwiftUI anchors. Stay above the album art.
    previous = None
    for mode, bottom in (("settings", 0.35), ("pull-25", 0.32),
                         ("pull-50", 0.27), ("pull-75", 0.21)):
        shot = folder / f"{mode}.png"
        data, width, signed_height, bits, stride, offset = bitmap(shot)
        height = abs(signed_height)
        def pixel(x, y):
            row = height - 1 - y if signed_height > 0 else y
            start = offset + row * stride + x * (bits // 8)
            b, g, r = data[start:start+3]
            return r, g, b
        if mode == "settings":
            # The custom blue gradient must replace the neutral placeholder.
            area = [pixel(width * i // 100, height * j // 100)
                    for i in range(7, 13) for j in range(22, 30)]
            assert median(b - r for r, g, b in area) > 10, shot
        else:
            # A bright magenta player under the settings must stay hidden.
            edges = [pixel(x, y) for x in (width // 100, width * 99 // 100)
                     for y in range(height // 8, height * 9 // 10, 8)]
            assert median(min(r, b) - g for r, g, b in edges) < 15, shot
        rows = []
        for y in range(height // 14, int(height * bottom), 3):
            for x in range(0, width, 3):
                r, g, b = pixel(x, y)
                if r > g + 18 and g > b + 12 and r > 1.5 * b and r > 42:
                    rows.append(y)
        assert len(rows) > 100, f"Missing profile photo in {shot}"
        center = median(rows)
        if previous is not None:
            # A jump to the header on frame one, a frozen or a duplicated
            # photo must not pass simply because the handle still moves.
            assert 0.005 < (previous - center) / height < 0.095, (shot, previous, center)
        previous = center
        print(f"{folder.name}/{mode} avatar y={center} px", flush=True)

def capture(device, role):
    directory = Path(sim("get_app_container", device, bundle, "data")) / "Documents"
    directory.mkdir(exist_ok=True)
    ready = directory / "weekly-ready"
    error = directory / "weekly-error"
    ready.unlink(missing_ok=True)
    error.unlink(missing_ok=True)
    env = dict(os.environ, SIMCTL_CHILD_SPECTRUM_QA_CASE="weekly", SIMCTL_CHILD_WEEKLY_DEVICE=role)
    print(sim("launch", "--terminate-running-process", device, bundle,
              "-MT.interfaceLanguage", "ru", env=env, timeout=180), flush=True)
    seen = set()
    deadline = time.monotonic() + 180
    while True:
        if error.exists():
            raise RuntimeError(error.read_text())
        if time.monotonic() > deadline:
            raise TimeoutError(f"{role}: weekly fixture stalled after {len(seen)} captures")
        if not ready.exists():
            time.sleep(0.1)
            continue
        token = ready.read_text().strip()
        if token == "done":
            break
        assert re.fullmatch(r"(spectrum|classic|liquid)/[a-z0-9-]+", token) and token not in seen, token
        image = out / role / f"{token}.png"
        image.parent.mkdir(parents=True, exist_ok=True)
        sim("io", device, "screenshot", image, timeout=160)
        with image.open("rb") as png:
            assert png.read(8) == b"\x89PNG\r\n\x1a\n", image
            png.seek(-8, 2)
            assert png.read(4) == b"IEND", image
        seen.add(token)
        ready.unlink()
        deadline = time.monotonic() + 120
    assert len(seen) == (90 if role == "iphone" else 18), seen
    if role == "iphone":
        verify_exports(directory / "weekly-exports")
        for skin in ("spectrum", "classic", "liquid"):
            verify_reveal(out / role / skin)
    print(f"Captured {len(seen)} native weekly screens on {role}", flush=True)

if phase == "primary":
    try:
        capture(primary, "iphone")
    finally:
        sim("terminate", primary, bundle, check=False)
    sys.exit(0)

# The shared runner is memory-constrained. Finish the player and gesture
# checks before booting a tablet. Never run two simulator OSes concurrently.
assert phase == "additional"
if primary:
    sim("shutdown", primary, timeout=90, check=False)
devices = json.loads(sim("list", "devices", "available", "-j"))["devices"]
runtime = next(key for key, items in sorted(devices.items(), reverse=True)
               if ".iOS-" in key and any(d["udid"] == primary if primary else "iPad" in d["name"] for d in items))
pool = [d for d in devices[runtime] if d["udid"] != primary and d["state"] == "Shutdown"]
for role, pattern in [("ipad", r"iPad"), ("compact", r"iPhone (SE|1[23] mini|1[67]e)")]:
    choices = [d for d in pool if re.search(pattern, d["name"])]
    target = min(choices, key=lambda d: ("mini" not in d["name"], "Pro" in d["name"]), default=None)
    if not target:
        print(f"::notice::No {role} simulator installed for {runtime}")
        continue
    device = target["udid"]
    print(f"Weekly capture on {target['name']}", flush=True)
    try:
        sim("bootstatus", device, "-b", timeout=330)
        sim("install", device, app, timeout=90)
        sim("status_bar", device, "override", "--time", "9:41", "--batteryLevel", "100", check=False)
        capture(device, role)
    finally:
        # Shutdown terminates the app, even if installation never finished.
        sim("shutdown", device, timeout=90, check=False)
PY
