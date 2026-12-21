#!/usr/bin/env python3
"""Stage optional HTDemucs FP16 weights for an extended APK. No app-time networking."""
import hashlib, os, pathlib, sys, tempfile, urllib.request
URL = "https://huggingface.co/ipsilondev/htdemucs-onnx/resolve/e4093f015babb1dab72eab47c93a3c4f77fd8f4c/htdemucs_fp16weights.onnx"
SHA = "d05c269d0178d2a72ad484b10b11dd370193fc923201c3b27a99f848745db70a"
SIZE = 165612636
dst = pathlib.Path(__file__).resolve().parents[1]/".phonon-models/assets/phonon/htdemucs.onnx"
def valid(p):
    if not p.is_file() or p.stat().st_size != SIZE: return False
    with p.open("rb") as f: return hashlib.file_digest(f, "sha256").hexdigest() == SHA
if not valid(dst):
    dst.parent.mkdir(parents=True, exist_ok=True)
    file = tempfile.NamedTemporaryFile(dir=dst.parent,delete=False)
    tmp=pathlib.Path(file.name)
    try:
        with file, (open(sys.argv[1],"rb") if len(sys.argv)>1 else urllib.request.urlopen(URL, timeout=90)) as src:
            total=0
            while block:=src.read(1<<20):
                total+=len(block)
                if total>SIZE: raise ValueError("Oversized model")
                file.write(block)
        if not valid(tmp): raise ValueError("HTDemucs model size or SHA-256 differs")
        os.replace(tmp,dst)
    finally:
        if tmp.exists(): tmp.unlink()
print("Prepared optional Phonon 3 model:",SHA)
