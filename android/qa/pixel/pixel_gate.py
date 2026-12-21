#!/usr/bin/env python3
"""Compare only matched, lossless native frames. Exit 0 exact, 1 different, 2 invalid or incomplete."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import sys

from PIL import Image, ImageChops, ImageCms

Image.MAX_IMAGE_PIXELS = 32_000_000
SRGB = ImageCms.createProfile("sRGB")
HEX = re.compile(r"[0-9a-f]{64}")
SHA = re.compile(r"[0-9a-f]{40}")
NAME = re.compile(r"[a-z0-9][a-z0-9._-]{0,80}")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def data(path):
    with path.open(encoding="utf-8") as file:
        result = json.load(file)
    require(isinstance(result, dict), f"{path} expected object")
    require(result.get("schema") == 1, f"{path} unsupported schema")
    return result


def entries(obj, label):
    rows = obj.get("cases")
    require(isinstance(rows, list) and rows, f"{label} has no cases")
    names = [row.get("id") for row in rows]
    require(all(isinstance(n, str) and NAME.fullmatch(n) for n in names)
            and len(names) == len(set(names)), f"{label} has invalid/duplicate case ids")
    return dict(zip(names, rows))


def verify_platform(manifest, spec, platform):
    require(manifest.get("platform") == platform, f"{platform} manifest is mislabelled")
    for field in ("fixture_sha256", "locale", "timezone", "scale", "viewport"):
        require(manifest.get(field) == spec[field], f"{platform} {field} differs from spec")
    require(bool(HEX.fullmatch(spec["fixture_sha256"])), "Fixture hash must be SHA-256")
    require(bool(SHA.fullmatch(manifest.get("commit", ""))), f"{platform} missing exact git SHA")
    if platform == "ios":
        require(manifest["commit"] == spec["ios_baseline"], "iOS baseline revision mismatched")
    for field in ("device", "os_build", "renderer"):
        require(isinstance(manifest.get(field), str) and bool(manifest[field].strip()),
                f"{platform} missing {field} provenance")
    require(manifest.get("unprofiled_color_space") == "sRGB",
            f"{platform} unprofiled PNGs require attested capture color space")


def raster(root, frame, viewport, owned):
    rel = Path(frame["png"])
    require(rel.suffix.lower() == ".png" and not rel.is_absolute() and ".." not in rel.parts,
            f"Invalid relative lossless image path {rel}")
    path = (root / rel).resolve()
    require(path.is_relative_to(root.resolve()) and path.is_file(), f"Missing or escaped file {rel}")
    raw = path.read_bytes()
    require(bool(HEX.fullmatch(frame.get("sha256", ""))) and sha256(raw).hexdigest() == frame["sha256"],
            f"Hash mismatch for {rel}")
    with Image.open(BytesIO(raw)) as image:
        require(image.format == "PNG" and getattr(image, "n_frames", 1) == 1,
                f"{rel} is not a single-frame lossless PNG")
        require(tuple(image.size) == tuple(viewport), f"Viewport mismatch for {rel}: {image.size} (no resizing)")
        image.load()
        source_rgba = image.convert("RGBA")
        rgb = source_rgba.convert("RGB")
        profile = image.info.get("icc_profile")
        if profile:
            rgb = ImageCms.profileToProfile(rgb, ImageCms.ImageCmsProfile(BytesIO(profile)),
                                             SRGB, renderingIntent=1, outputMode="RGB")
        alpha = source_rgba.getchannel("A")
        # Screenshots must be fully composited. Ignore neither transparent nor platform text pixels.
        require(alpha.getextrema() == (255, 255), f"{rel} is not an opaque screenshot")
        return rgb.crop(owned)


def maximum_channel(rgb):
    r, g, b = rgb.split()
    return ImageChops.lighter(ImageChops.lighter(r, g), b)


def compare_args(spec_path, ios, android, out):
    spec = data(spec_path)
    manifests = {key: data(root / "capture.json") for key, root in (("ios", ios), ("android", android))}
    for key, manifest in manifests.items():
        verify_platform(manifest, spec, key)
    sizes = spec["viewport"]
    require(isinstance(sizes, list) and len(sizes) == 2 and
            all(type(v) is int and 0 < v <= 6000 for v in sizes), "Invalid viewport")
    require(type(spec["scale"]) is int and 1 <= spec["scale"] <= 4, "Invalid native scale")
    expected = entries(spec, "spec")
    actual = {k: entries(d, k) for k, d in manifests.items()}
    for key, rows in actual.items():
        require(set(rows) == set(expected), f"{key} coverage mismatch: missing {set(expected) - set(rows)}, unexpected {set(rows) - set(expected)}")

    report = {"schema": 1, "ios": manifests["ios"]["commit"], "android": manifests["android"]["commit"],
              "fixture_sha256": spec["fixture_sha256"], "pixel_budget": 0, "cases": {}}
    mismatch = False
    for name, config in expected.items():
        owned = config["owned"]
        require(isinstance(owned, list) and len(owned) == 4 and all(type(i) is int for i in owned),
                f"{name} invalid owned rectangle")
        l, top, r, b = owned
        require(0 <= l < r <= sizes[0] and 0 <= top < b <= sizes[1], f"{name} rectangle outside viewport")
        times = config["time_us"]
        require(isinstance(times, list) and 1 <= len(times) <= 360
                and all(type(t) is int and -2_000_000 <= t <= 12_000_000 for t in times)
                and times == sorted(set(times)), f"{name} invalid ordered reference timestamps")
        minimum = config["minimum_distinct"]
        require(type(minimum) is int and 1 <= minimum <= len(times), f"{name} invalid motion coverage")
        if len(times) > 1:
            require(minimum >= 2 and 0 in times and times[-1] > 0, f"{name} unstable/non-motion trace")
        pair = {k: rows[name] for k, rows in actual.items()}
        for key, row in pair.items():
            for field in ("theme", "state_sha256", "reduced_motion"):
                require(row.get(field) == config[field], f"{key} {name} has wrong {field}")
            require([f["t_us"] for f in row["frames"]] == times, f"{key} {name} missing or mismatched timestamps")
        require(bool(HEX.fullmatch(config["state_sha256"])), f"{name} lacks fixed state SHA-256")

        distinct = {"ios": set(), "android": set()}
        frame_report = []
        diff_frames = 0
        for index, timestamp in enumerate(times):
            ref = raster(ios, pair["ios"]["frames"][index], sizes, owned)
            got = raster(android, pair["android"]["frames"][index], sizes, owned)
            for key, im in (("ios", ref), ("android", got)):
                distinct[key].add(sha256(im.tobytes()).hexdigest())
            diff = ImageChops.difference(ref, got)
            maximum = maximum_channel(diff)
            hist = maximum.histogram()
            changed = ref.width * ref.height - hist[0]
            box = maximum.getbbox()
            frame_report.append({"t_us": timestamp, "changed_pixels": changed, "max_channel": maximum.getextrema()[1],
                                 "bounds": [box[0]+l, box[1]+top, box[2]+l, box[3]+top] if box else None})
            if changed:
                mismatch = True
                diff_frames += 1
                if diff_frames <= 12:
                    case_dir = out / name
                    case_dir.mkdir(parents=True, exist_ok=True)
                    # Preserve original contrast and generate a separately labelled visible expansion.
                    diff.save(case_dir / f"{index:03d}-difference.png")
                    mask = maximum.point(lambda p: 255 if p else 0)
                    Image.composite(Image.new("RGB", got.size, (255, 0, 94)),
                                    got.convert("L").convert("RGB"), mask).save(case_dir / f"{index:03d}-pixel-mask.png")
        for key, hashes in distinct.items():
            require(len(hashes) >= minimum, f"{key} {name} repeated a frozen frame (only {len(hashes)} distinct)")
        report["cases"][name] = {"owned_rectangle": owned, "pixels_per_frame": (r-l)*(b-top),
                                 "compared_frames": len(times), "different_frames": diff_frames,
                                 "distinct": {k: len(v) for k, v in distinct.items()}, "frames": frame_report}
    report["exact"] = not mismatch
    out.mkdir(parents=True, exist_ok=True)
    (out / "pixel-report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"{'EXACT' if not mismatch else 'DIFFERENT'}: {len(expected)} cases; see {out / 'pixel-report.json'}")
    return int(mismatch)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("spec", "ios", "android", "output"):
        parser.add_argument(key, type=Path)
    p = parser.parse_args()
    try:
        # A stale diff cannot be mistaken for an artifact from the current run.
        require(not p.output.exists() or not any(p.output.iterdir()), "Output must be absent or empty")
        return compare_args(p.spec, p.ios, p.android, p.output)
    except (OSError, ValueError, KeyError, TypeError, ImageCms.PyCMSError) as exc:
        print(f"INCOMPLETE: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
