#!/usr/bin/env python3
"""Independent deterministic synthetic fixtures. No project/user music, no generated chart expectations."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import struct
import sys
import wave

BASELINE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
TRAIN_RATE = 44_100
TRAIN_FRAMES = TRAIN_RATE * 4 + 71
CONTROL_RATE = 22_050
CONTROL_FRAMES = 2 * CONTROL_RATE + 13
HOLDOUT_FRAMES = TRAIN_RATE * 5 + 103
TRAIN_MARKERS = (
    (0, 0, 4096, "startup-edge"),
    (2171, 1, -4096, "startup-independent"),
    (6144, 0, 8192, "left-even-fit"),
    (8193, 0, 8192, "left-odd-fit"),
    (12160, 1, 8192, "right-even-fit"),
    (16385, 1, 8192, "right-odd-fit"),
    (19584, 0, -8192, "left-even-sign"),
    (22787, 0, -8192, "left-odd-sign"),
    (26304, 1, -8192, "right-even-sign"),
    (30013, 1, -8192, "right-odd-sign"),
    (34086, 0, 2048, "left-even-amplitude"),
    (37429, 1, 2048, "right-odd-amplitude"),
    (40510, 0, 16384, "left-even-level"),
    (43937, 0, 16384, "left-odd-level"),
    (48480, 1, 16384, "right-even-level"),
    (52225, 1, 16384, "right-odd-level"),
    # Isolated aligned/opposed channels test a matrix, not a stereo-average assumption.
    (70122, 0, 1024, "superposition-left"),
    (70122, 1, -8192, "superposition-right"),
    (TRAIN_FRAMES-3, 1, 4096, "end-edge-right"),
    (TRAIN_FRAMES-1, 0, -2048, "end-edge-left"),
)
CONTROL_MARKERS = (
    (0, 0, 2048, "startup-edge-left"),
    (1025, 1, 8192, "right-only-odd"),
    (4096, 0, -8192, "left-only-even"),
    (8193, 1, -8192, "right-only-odd-negative"),
    (12160, 0, 8192, "left-only-even-positive"),
    (15999, 0, 8192, "equal-lanes-left"),
    (15999, 1, 8192, "equal-lanes-right"),
    (21315, 0, 8192, "opposed-lanes-left"),
    (21315, 1, -8192, "opposed-lanes-right"),
    (CONTROL_FRAMES-1, 1, -4096, "end-edge-right"),
)


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def triangle(frame: int, hz: int, rate: int) -> int:
    phase = (frame * hz * 65536 // rate) & 65535
    return 32768 - abs(phase - 32768) * 2


def tones(rate: int, frames: int) -> bytearray:
    """Holdout has different signal and roles; this does not reuse training impulse positions."""
    score = (
        (0, 123, 350, 2, 73, 113, 1800),
        (1, 433, 211, 7, 589, 1361, 5400),
        (1, 787, 263, 29, 317, 4511, 7100),
        (0, 911, 330, 13, 219, 2003, 6200),
        (1, 1491, 340, 9, 953, 67, 11700),
        (0, 1547, 405, 11, 733, 4999, 9500),
        (0, 2083, 470, 21, 1741, 431, 24100),
        (1, 2231, 207, 16, 2609, 1151, 13100),
        (0, 2707, 221, 12, 439, 6571, 7800),
        (1, 2713, 381, 3, 6143, 3557, 19200),
        (0, 3363, 357, 23, 947, 2083, 17300),
        (1, 3409, 231, 43, 311, 2777, 10300),
        (1, 3879, 487, 65, 103, 499, 7800),
        (0, 4301, 559, 81, 6673, 379, 11400),
        (0, 4903, 120, 27, 4297, 593, 4800),
        (1, 4927, 77, 41, 3559, 1597, 8200),
    )
    lanes = [[0] * frames, [0] * frames]
    for lane, start_ms, length_ms, start_phase, f, g, peak in score:
        start, length = start_ms*rate//1000, length_ms*rate//1000
        high = min(frames, start+length)
        a, r = max(1, rate*7//1000), max(1, length//5)
        for pos in range(start, high):
            j=pos-start
            gain=min(32768, j*32768//a, (length-j-1)*32768//r)
            freqs=(triangle(j+start_phase, f, rate)*3+triangle(j, g, rate)*2)//5
            lanes[lane][pos] += peak * gain * freqs // (32768*32768)
    out = bytearray()
    for a,b in zip(*lanes):
        out.extend(struct.pack("<hh", max(-32768,min(32767,a)),max(-32768,min(32767,b))))
    return out


def impulses(frames: int, markers: tuple) -> bytearray:
    out=bytearray(frames*4)
    seen=set()
    for pos,ch,value,_ in markers:
        if not (0 <= pos < frames and ch in (0,1) and (pos,ch) not in seen and -32768 <= value <= 32767):
            raise ValueError("Invalid training impulse address/value")
        seen.add((pos,ch))
        struct.pack_into("<h",out,4*pos+2*ch,value)
    return out


def generate(out: Path):
    if out.exists() and any(out.iterdir()):
        raise ValueError("Use a new fixture directory")
    out.mkdir(parents=True,exist_ok=True)
    records=[]
    cases={
        "stereo_44100_train": (TRAIN_RATE,TRAIN_FRAMES,"training",impulses(TRAIN_FRAMES,TRAIN_MARKERS),TRAIN_MARKERS),
        "stereo_44100_holdout": (TRAIN_RATE,HOLDOUT_FRAMES,"held-out",tones(TRAIN_RATE,HOLDOUT_FRAMES),()),
        "stereo_22050_channels": (CONTROL_RATE,CONTROL_FRAMES,"channel-control",impulses(CONTROL_FRAMES,CONTROL_MARKERS),CONTROL_MARKERS),
    }
    for name,(rate,frames,role,audio,markers) in cases.items():
        path=out/f"{name}.wav"
        with wave.open(str(path),"wb") as w:
            w.setparams((2,2,rate,0,"NONE","not compressed"))
            w.writeframes(audio)
        d=digest(path.read_bytes())
        records.append(dict(name=name,file=path.name,rate=rate,sample_rate=rate,frames=frames,channels=2,encoding="s16le",
                            role=role,sha256=d,seed_hex=d[:16],pcm16_sha256=digest(audio),
                            markers=[dict(inputFrame=pos,channel=ch,pcm16=value,role=why) for pos,ch,value,why in markers]))
    manifest=dict(schema=1,baseline=BASELINE,source="independent generated stereo format/phase acceptance",cases=records)
    (out/"inputs.json").write_text(json.dumps(manifest,indent=2)+"\n")
    return manifest


if __name__=="__main__":
    data=generate(Path(sys.argv[1]))
    for c in data["cases"]: print(c["sha256"],c["sample_rate"],c["frames"],c["role"],c["file"])
