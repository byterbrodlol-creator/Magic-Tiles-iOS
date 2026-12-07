#!/usr/bin/env bash
# Development-only, run on macOS 14+ with Python 3.11 and Xcode.
set -euo pipefail
out="${1:?usage: bash prepare-model.sh OUTPUT_DIRECTORY}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
revision=d6fe735f2c485f88cce9db123f4bacc3a9d3f02a
python3.11 -m venv "$out/venv"
source "$out/venv/bin/activate"
python -m pip install 'torch==2.8.0' 'torchaudio==2.8.0' 'demucs==4.0.1' 'coremltools==9.0' 'numpy==2.0.2' 'einops==0.8.2'
curl --fail --location --retry 3 "https://raw.githubusercontent.com/dexxdean/htdemucs-coreml/$revision/convert.py" -o "$out/convert.py"
python "$out/convert.py" --segment 7.8 --fp16 --compute-units cpu_and_gpu --output "$out/PhononDemucs.mlpackage"
xcrun coremlcompiler compile "$out/PhononDemucs.mlpackage" "$out"
du -sh "$out/PhononDemucs.mlmodelc"
# Record the exact produced artifact; this is not an independently verified golden hash.
(cd "$out" && find PhononDemucs.mlmodelc -type f -print | LC_ALL=C sort | while IFS= read -r p; do shasum -a 256 "$p"; done) > "$out/compiled-sha256.txt"
