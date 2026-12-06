"""Download exact, unmodified Spotify Basic Pitch model exports."""
import argparse
import hashlib
from pathlib import Path
from urllib.request import urlopen

REVISION = "fa5997af0a8210982619003269994a1be25eddf3"
ROOT = f"https://raw.githubusercontent.com/spotify/basic-pitch/{REVISION}/basic_pitch/saved_models/icassp_2022"
FILES = {
    "nmp.onnx": "2c3c1d144bfa61ad236e92e169c13535c880469a12a047d4e73451f2c059a0ec",
    "nmp.mlpackage/Manifest.json": "c1fa5ef8acc34703edcd4e90e9a8640bd4673d9f3a68753c3b9d1ca0365e2928",
    "nmp.mlpackage/Data/com.apple.CoreML/model.mlmodel": "af7bf7d49bc167e0bf0c30aa2ca6b432c3e10df048d2dd4173ff3a738c020858",
    "nmp.mlpackage/Data/com.apple.CoreML/weights/weight.bin": "691a6b63c7ddcdde0ee131ff3986dcb1250df47cd738612efde966ba9b4c99cd",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("format", choices=["onnx", "coreml"])
    parser.add_argument("destination", type=Path)
    options = parser.parse_args()
    for name, expected in FILES.items():
        if name.endswith(".onnx") != (options.format == "onnx"):
            continue
        path = options.destination / name
        if path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == expected:
            continue
        with urlopen(f"{ROOT}/{name}", timeout=20) as response:
            data = response.read(2_000_000)
        if hashlib.sha256(data).hexdigest() != expected:
            raise SystemExit(f"Model hash mismatch: {name}")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


if __name__ == "__main__":
    main()
