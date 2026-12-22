"""Measure unchanged native WAV ingress and isolate DSP with exact measured iOS samples."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import struct
import zipfile

from compare_charts import DIFFICULTY, REFERENCE, json_read, note_stream, require

CASES = ("polyphonic", "polyphonic_stereo_44k")
SRC_FILES = ("ios-phonon-source-receipt.json", "ios-phonon-ingress.json", "inputs.json",
             *(f"{name}.native-mono.f32le" for name in CASES))
CORE = (2, 4, 5)
SWIFT_SOURCE = 'ebbcc1e39b252b3f1a4bb473415b12f34475b9d8a342c71ffbe41d4e34253830'
MAX_PCM = 40 * 22_050 * 4


def digest(b):
    return hashlib.sha256(b).hexdigest()


def stage(zip_path, expected_sha, inputs, out):
    """Only copy the small reviewed artifact's named entrypoints, never unzip unknown paths."""
    archive = Path(zip_path)
    require(0 < archive.stat().st_size < 24 * 1024**2, "oversized/missing iOS archive")
    require(digest(archive.read_bytes()) == expected_sha, "unverified iOS archive digest")
    out.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(archive) as z:
        names = z.namelist()
        for f in (*SRC_FILES, "SHA256SUMS"):
            require(names.count(f) == 1 and 0 < z.getinfo(f).file_size <= MAX_PCM, "missing or invalid archive entry: " + f)
        raw = z.read("SHA256SUMS")
        hashes = {}
        for line in raw.decode("ascii").splitlines():
            sha, name = line.split()
            require(name not in hashes and name in SRC_FILES, "unrecognized or duplicate inner hash")
            hashes[name] = sha
        require(set(hashes) == set(SRC_FILES), "not all native files are pinned")
        for f in SRC_FILES:
            b = z.read(f)
            require(digest(b) == hashes[f], "inner hash mismatch: " + f)
            if f == "inputs.json":
                require(b == Path(inputs, "inputs.json").read_bytes(), "Native WAV corpus differs")
            Path(out, f).write_bytes(b)
    Path(out, "SHA256SUMS").write_bytes(raw)
    swift = json_read(out / "ios-phonon-source-receipt.json")
    require(tuple(swift.get(k) for k in ("schema", "referenceCommit", "recordedSource", "recordedSourceSha256"))
            == ("native-phonon-ingress-source/v1", REFERENCE, "Native/PhononAudio.swift", SWIFT_SOURCE)
            and swift.get("qaObservationOnly") is True, "wrong or altered native converter")
    read_cases(out / "ios-phonon-ingress.json", "ios")


def read_cases(path, platform):
    report = json_read(path)
    require(tuple(report.get(k) for k in ("schema", "platform", "referenceCommit", "sampleFormat", "endian"))
            == ("magic-phonon-ingress/v1", platform, REFERENCE, "Float32", "little"), "wrong platform or PCM report")
    require(tuple(report.get(k) for k in ("abi", "analysisRevision", "generatorRevision")) == CORE, "Phonon wire revision differs")
    rows = report["candidates"]
    require(len(rows) == len(CASES) and {r["fixture"] for r in rows} == set(CASES), "fixture plan differs")
    return {r["fixture"]: r for r in rows}


def read_pcm(root, name, receipt):
    rate, count = receipt["fedRate"], receipt["fedFrames"]
    require(rate == 22050 and type(count) is int and 0 < 4 * count <= MAX_PCM, "incorrect PCM shape")
    chunks = receipt["chunkFrameCounts"]
    require(all(type(n) is int and 0 < n <= 8192 for n in chunks) and sum(chunks) == count, "incorrect PCM chunks")
    require(receipt["pcmFile"] == name, "PCM filename differs")
    path = root / name
    require(path.stat().st_size == count * 4, "incorrect stored PCM length")
    b = path.read_bytes()
    require(digest(b) == receipt["pcmSha256"], "PCM SHA mismatch")
    require(all(math.isfinite(v) for (v,) in struct.iter_unpack("<f", b)), "non-finite sample")
    return b


def charts(rowset):
    require(len(rowset) == len(DIFFICULTY) and {c["difficulty"] for c in rowset} == set(DIFFICULTY), "incomplete difficulty set")
    result = {}
    for c in rowset:
        require("onsetUs" in c and "holdUs" in c, "native wire ticks absent")
        result[c["difficulty"]] = list(note_stream(dict(c, engine="Phonon DSP")))
    return result


def compare_maps(want, got):
    results = {}
    for difficulty in DIFFICULTY:
        a, b = want[difficulty], got[difficulty]
        diff = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
        exact = a == b
        results[difficulty] = dict(exact=exact, iosNotes=len(a), androidNotes=len(b))
        if not exact:
            results[difficulty].update(firstIndex=diff, ios=a[diff] if diff < len(a) else None,
                                       android=b[diff] if diff < len(b) else None)
    return results


def pcm_diff(a, b):
    # No tolerance or time shift. Energy/change diagnostics are not equality rules.
    aa, bb = [v for (v,) in struct.iter_unpack("<I", a)], [v for (v,) in struct.iter_unpack("<I", b)]
    first = next((i for i, (x, y) in enumerate(zip(aa, bb)) if x != y), min(len(aa), len(bb)))
    changed = sum(x != y for x, y in zip(aa, bb)) + abs(len(aa) - len(bb))
    value = lambda x, i: f"{x[i]:08x}" if i < len(x) else None
    return dict(exact=a == b, changedFloat32Samples=changed, iosFrames=len(aa), androidFrames=len(bb),
                firstDifferent=None if a == b else dict(index=first, iosBits=value(aa, first), androidBits=value(bb, first)))


def compare(inputs, ios_dir, android_dir):
    plan = json_read(inputs / "inputs.json")
    require(plan["baseline"] == REFERENCE and plan["schema"] == 1, "wrong WAV provenance")
    source = {x["name"]: x for x in plan["cases"]}
    apple = read_cases(ios_dir / "ios-phonon-ingress.json", "ios")
    android = read_cases(android_dir / "android-phonon-ingress.json", "android")

    result = {}
    for name in CASES:
        case, ios, dri = source[name], apple[name], android[name]
        file = inputs / f"{name}.wav"
        require(case["file"] == file.name and 0 < file.stat().st_size < 8 * 1024**2, "fixture WAV missing")
        sha = digest(file.read_bytes())
        require(sha == case["sha256"] == ios["audioSha256"] == dri["audioSha256"], "mismatched WAV bytes")
        require(sha[:16] == case["seed_hex"] == ios["seed"] == ios["engineSeed"] == dri["seed"], "mismatched deterministic seed")
        provenance = tuple(case[k] for k in ("sample_rate", "frames", "channels"))
        for product in (ios, dri):
            require(provenance == tuple(product[k] for k in ("sourceRate", "sourceFrames", "sourceChannels")), "source PCM stream shape differs")
        require(ios["actualBackend"] == "DSP fallback", "iOS receipt is not a native DSP path")
        backend = dri["actualAndroidNeuralBackend"]
        require(backend in ("ONNX hybrid", "DSP fallback"), "unrecognized Android model status")
        i_pcm = read_pcm(ios_dir, f"{name}.native-mono.f32le", ios)
        a_pcm = read_pcm(android_dir, f"{name}.android-mono.f32le", dri["ordinaryAndroidPcm"])
        require(dri["replayPcmSha256"] == digest(i_pcm), "Android did not replay the exact native accepted bytes")
        native_duration = min(int((provenance[1] / provenance[0]) * 1_000_000),
                              (ios["fedFrames"] * 1_000_000 + 11025) // 22050)
        require(dri["replayDurationUs"] == native_duration, "different chart duration")
        expected = charts(ios["maps"])
        require(all(expected.values()), "native positive control has no notes")
        normal, replay = charts(dri["ordinaryAndroidDsp"]), charts(dri["sameIosPcmAndroidDsp"])
        charts(dri["ordinaryAndroidNeural"]) # validate wire only, no paired iOS inference in this probe
        result[name] = dict(audioSha256=sha, seed=sha[:16], ordinaryPcm=pcm_diff(i_pcm, a_pcm),
                            ordinaryDsp=compare_maps(expected, normal), equalIngressDsp=compare_maps(expected, replay),
                            androidNeuralBackend=backend, hybridComparable=False)
    score = lambda attr: sum(row["exact"] for case in result.values() for row in case[attr].values())
    return dict(schema="magic-phonon-ingress-isolation/v1", referenceCommit=REFERENCE,
                approach="Exact synthetic WAV bytes / ordinary Android decoder independently compared with real native iOS bytes; same-iOS-PCM Android JNI replay isolates shared DSP only.",
                nChartPairs=len(CASES) * len(DIFFICULTY), ordinaryDspExact=score("ordinaryDsp"),
                equalIngressDspExact=score("equalIngressDsp"), hybridComparable=False, fixtures=result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    a = sub.add_parser("stage")
    for field in ("archive", "sha256", "inputs", "ios"):
        a.add_argument(field, type=Path if field != "sha256" else str)
    b = sub.add_parser("compare")
    for field in ("inputs", "ios", "android", "report"):
        b.add_argument(field, type=Path)
    p = parser.parse_args()
    if p.command == "stage":
        stage(p.archive, p.sha256, p.inputs, p.ios)
        return
    result = compare(p.inputs, p.ios, p.android)
    out = json.dumps(result, indent=2, sort_keys=True) + "\n"
    p.report.write_text(out)
    print(out, end="")
    if result["equalIngressDspExact"] != result["nChartPairs"]:
        raise SystemExit("Same measured PCM did not produce identical DSP output; do not conclude ingress explains all differences.")


if __name__ == "__main__":
    main()
