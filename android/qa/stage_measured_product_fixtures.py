#!/usr/bin/env python3
"""Stage two synthetic inputs and unedited iOS ordered notes for shipped app smoke."""
import hashlib
import json
import math
from pathlib import Path
import struct
import sys
import wave
import zipfile

BASELINE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
AUDIO = "d1c1213cfb35d2ce7f335895e45120488a81846644a3e5a53b57c7290a7cf8ae"
AVATAR = "edcae65f31606f65430cd2022ba6159e16a90b2a1651b48c2b24b19f3e489527"
WAV_ARCHIVE = "084384b54153c86091fce88d37b3200e9a5cbc553597e762686984dea5e3a7fb"
ART_ARCHIVE = "339be664e85ea2da179ea34368fdc7659c466c2b86a5cbde06e0e7026fb12e71"
CHART_ARCHIVE = "e85741c464bded07d5ab815daa7b3909febf9ef518a3d7526d2afc634f7373d0"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read(path, expected, entry, maximum):
    if not 0 < path.stat().st_size <= 40 * 1024**2 or sha(path.read_bytes()) != expected:
        raise ValueError(f"{path.name}: wrong immutable native archive")
    with zipfile.ZipFile(path) as z:
        if z.namelist().count(entry) != 1 or not 0 < z.getinfo(entry).file_size <= maximum:
            raise ValueError(f"{path.name}: wrong native fixture entry")
        return z.read(entry)


def pcm16(x):
    v=max(-1.0, min(32767/32768, x))*32768
    return math.floor(v+0.5) if v>=0 else math.ceil(v-0.5)


def main(wav, art, chart, out):
    out.mkdir(parents=True, exist_ok=True)
    photo=read(art,ART_ARCHIVE,"weekly-native-art/weekly-art-50.jpg", 128*1024)
    if len(photo)!=86_965 or sha(photo)!=AVATAR:
        raise ValueError("Wrong avatar")
    (out/"weekly-art-50.jpg").write_bytes(photo)
    raw=read(wav,WAV_ARCHIVE,"polyphonic.f32",12*22050*4)
    if len(raw)!=12*22050*4:
        raise ValueError("Wrong audio source shape")
    target=out/"adaptive-stereo.wav"
    with wave.open(str(target),"wb") as w:
        w.setparams((2,2,44100,0,"NONE","not compressed"))
        body=bytearray()
        for (f,) in struct.iter_unpack("<f",raw):
            if not math.isfinite(f):
                raise ValueError("Nonfinite source")
            body.extend(struct.pack("<hh",pcm16(f),pcm16(f*.75))*2)
        w.writeframes(body)
    if sha(target.read_bytes())!=AUDIO:
        raise ValueError("Stereo WAV is not byte-identical to native fixture")
    data=json.loads(read(chart,CHART_ARCHIVE,"chart-reference/ios-chart-capture.json",5*1024**2))
    if (data["schema"],data["referenceCommit"],data["platform"])!=("magic-chart-capture/v1",BASELINE,"ios"):
        raise ValueError("Unverified iOS chart producer")
    cases=[c for c in data["cases"] if (c["fixture"],c["engine"],c["ingress"])==
           ("polyphonic_stereo_44k","Adaptive","wav-file")]
    if (len(cases)!=4 or {c["difficulty"] for c in cases}!={"Easy","Normal","Hard","Expert"} or
        any(c["audioSha256"]!=AUDIO or c["actualBackend"]!="Adaptive native" or not c["notes"] for c in cases)):
        raise ValueError("Missing or different original native chart")
    (out/"ios-adaptive-stereo.json").write_text(json.dumps(dict(referenceCommit=BASELINE,audioSha256=AUDIO,cases=cases),
                                                            indent=2)+"\n")
    files=("weekly-art-50.jpg","adaptive-stereo.wav","ios-adaptive-stereo.json")
    (out/"SHA256SUMS").write_text("".join(f"{sha((out/name).read_bytes())}  {name}\n" for name in files))


if __name__=="__main__":
    main(*map(Path,sys.argv[1:]))
