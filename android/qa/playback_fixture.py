#!/usr/bin/env python3
"""Generate original playback fixtures, or read only Magic Tiles' own media state."""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
import re
import struct
import subprocess
import sys
import wave
import zlib

PKG = "dev.magictiles.android"
LYRICS = (
    "[00:01.100]<00:01.100>Silver <00:01.700>light\n"
    "[00:04.200]Waiting here\n"
    "[00:22.000]Return\n"
    "[00:30.000]\n"
    "[00:44.000]Amber marker\n"
)


def generate(out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    rate = 16000
    bank: dict[int, bytes] = {}

    def second(freq_hz: int) -> bytes:
        if freq_hz not in bank:
            bank[freq_hz] = b"".join(
                struct.pack("<h", round(1450 * math.sin(2 * math.pi * freq_hz * i / rate)
                                        * min(1.0, i / 90, (rate - 1 - i) / 90)
                                        * (1.0 if i < 1400 else .30)))
                for i in range(rate)
            )
        return bank[freq_hz]

    def audio(path: Path, blocks: list[tuple[int, int]]) -> None:
        with wave.open(str(path), "wb") as w:
            w.setparams((1, 2, rate, 0, "NONE", "not compressed"))
            for duration, frequency in blocks:
                for _ in range(duration):
                    w.writeframesraw(second(frequency))

    audio(out / "Fixture A.wav", [(20, 330), (20, 440), (20, 550), (20, 660), (295, 440)])
    audio(out / "Fixture B.wav", [(90, 770)])
    (out / "Fixture A.lrc").write_text(LYRICS, encoding="utf-8")

    def chunk(name: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

    w = h = 96
    pix = b"".join(b"\x00" + b"".join((bytes((35, 205, 200)) if (x + y) // 12 % 2 else bytes((200, 80, 60)))
                                        for x in range(w)) for y in range(h))
    art = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    art += chunk(b"IDAT", zlib.compress(pix)) + chunk(b"IEND", b"")
    (out / "Fixture cover.png").write_bytes(art)
    files = ("Fixture A.wav", "Fixture B.wav", "Fixture A.lrc", "Fixture cover.png")
    print(json.dumps({name: hashlib.sha256((out / name).read_bytes()).hexdigest() for name in files}, indent=2))


def extract(text: str) -> list[dict[str, object]]:
    # Match the package field within each record; never treat another app playing as ours.
    parts = re.split(r"(?m)^\s*package\s*=\s*(\S+)\s*$", text)
    results: list[dict[str, object]] = []
    for package, details in zip(parts[1::2], parts[2::2]):
        if package != PKG:
            continue
        lines = details.splitlines()
        # The next MediaSessionRecord line precedes its package field on typical AOSP dumps.
        lines = lines[:65]
        state = next((line.strip() for line in lines if "state=PlaybackState" in line), "")
        metadata = next((line.strip() for line in lines if line.lstrip().startswith("metadata:")), "")
        state_match = re.search(r"PlaybackState\s*\{state=(?:[A-Z_]+\()?([0-9]+)", state)
        pos_match = re.search(r"(?:^|[, ])position=(\d+)", state)
        if state_match:
            results.append({
                "state": int(state_match.group(1)),
                "position_ms": int(pos_match.group(1)) if pos_match else None,
                "fixture": next((label for label in ("Fixture A", "Fixture B") if label in metadata), None),
            })
    return results


def snapshot(serial: str) -> None:
    # Not logcat, not screenshot, and does not print metadata from other apps.
    raw = subprocess.check_output(["adb", "-s", serial, "shell", "dumpsys", "media_session"], text=True)
    print(json.dumps({"serial": serial, "magic_tiles": extract(raw)}, indent=2))


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("generate", "snapshot"):
        raise SystemExit("usage: playback_fixture.py generate OUTPUT_DIR | snapshot ADB_SERIAL")
    if sys.argv[1] == "generate":
        generate(Path(sys.argv[2]))
    else:
        snapshot(sys.argv[2])
