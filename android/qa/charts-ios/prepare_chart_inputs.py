#!/usr/bin/env python3
"""Stage byte-identical native chart inputs from the published iOS benchmark, never library/user music."""
import hashlib
import json
import math
from pathlib import Path
import struct
import sys
import wave
import zipfile

BASELINE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
ARCHIVE_SHA256 = "084384b54153c86091fce88d37b3200e9a5cbc553597e762686984dea5e3a7fb"
NAMES = ("stable", "changing", "swing_and_triplets", "polyphonic", "noise")
RATE = 22050


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def encode16(sample):
    clipped = max(-1.0, min(32767/32768, sample)) * 32768
    return (math.floor(clipped+0.5) if clipped>=0 else math.ceil(clipped-0.5))


def make_wav(path, rate, channels, values):
    with wave.open(str(path),"wb") as w:
        w.setparams((channels,2,rate,0,"NONE","not compressed"))
        raw=bytearray()
        for row in values:
            raw.extend(struct.pack(f"<{channels}h",*(encode16(sample) for sample in row)))
        w.writeframes(raw)
    with wave.open(str(path),"rb") as w:
        return w.getnframes()


def main():
    archive,out=map(Path,sys.argv[1:])
    assert sha(archive)==ARCHIVE_SHA256,"Not the approved reference benchmark"
    assert not out.exists() or not any(out.iterdir()),"Use empty output directory"
    out.mkdir(parents=True,exist_ok=True)
    records=[]
    with zipfile.ZipFile(archive) as z:
        for name in NAMES:
            source=z.read(name+".f32")
            assert len(source) in (13*RATE*4,12*RATE*4,3*RATE*4)
            samples=[t[0] for t in struct.iter_unpack("<f",source)]
            assert all(math.isfinite(x) for x in samples)
            pcm=out/(name+".f32")
            pcm.write_bytes(source)
            target=out/(name+".wav")
            l=make_wav(target,RATE,1,((sample,) for sample in samples))
            assert l==len(samples)
            digest=sha(target)
            records.append(dict(name=name,file=target.name,sha256=digest,seed_hex=digest[:16],
                                frames=l,sample_rate=RATE,channels=1,encoding="s16le",raw_f32=pcm.name,
                                raw_sha256=sha(pcm)))
            if name=="polyphonic":
                path=out/"polyphonic_stereo_44k.wav"
                frames=make_wav(path,RATE*2,2,((s,s*.75) for s in samples for _ in range(2)))
                stereo_sha=sha(path)
                records.append(dict(name="polyphonic_stereo_44k",file=path.name,sha256=stereo_sha,
                                    seed_hex=stereo_sha[:16],frames=frames,sample_rate=RATE*2,
                                    channels=2,encoding="s16le"))
    data=dict(schema=1,source="Phonon-synthetic-benchmark",artifact=17433207338,run=50790873593,
              baseline=BASELINE,zip_sha256=ARCHIVE_SHA256,cases=records)
    (out/"inputs.json").write_text(json.dumps(data,indent=2)+"\n")
    print(f"Prepared {len(records)} hash-checked WAV cases and five distinct raw Float32 DSP-input cases.")

if __name__=="__main__":
    main()
