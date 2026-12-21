#!/usr/bin/env python3
"""Narrow exact-artifact probe for the Swift minimumGap arithmetic; not a full chart gate."""
import json
from pathlib import Path
import sys

import compare_charts as gate


def main():
    manifest_path, ios_path, android_path, out = map(Path, sys.argv[1:])
    manifest = gate.json_read(manifest_path)
    gate.require(manifest.get("baseline") == gate.REFERENCE, "Different native reference")
    expected = {(c["name"], "f32-core", "Adaptive", mode): c["raw_sha256"]
                for c in manifest["cases"] if "raw_sha256" in c for mode in gate.DIFFICULTY}
    gate.require(len(expected) == 20, "Expected the full twenty raw Adaptive cases")
    ios = {k:c for k,c in gate.read_capture(ios_path,"ios").items() if k[1:3] == ("f32-core","Adaptive")}
    android = {k:c for k,c in gate.read_capture(android_path,"android").items() if k[1:3] == ("f32-core","Adaptive")}
    gate.require(ios.keys() == android.keys() == expected.keys(), "A platform did not emit every exact raw Adaptive case")
    for key,digest in expected.items():
        gate.require(ios[key]["audioSha256"] == android[key]["audioSha256"] == digest, "Input PCM differs: " + str(key))
        gate.require(not ios[key].get("unsupported") and not android[key].get("unsupported"), "Actual analyzer did not run")
    finding = gate.compare(ios,android)
    mismatches = [i for i in finding["issues"] if i["reason"] == "different event stream"]
    finding["probe"] = "exact raw Adaptive note stream only; full parity not certified"
    finding["exactRawAdaptiveCases"] = len(expected) - len(mismatches)
    finding["probeVerdict"] = "EXACT" if not mismatches else "MISMATCH"
    finding["scope"] = "raw PCM only; no WAV/Phonon/Classic/VION claim"
    result = json.dumps(finding, indent=2, default=str) + "\n"
    out.write_text(result,encoding="utf-8")
    print(f'{finding["exactRawAdaptiveCases"]}/{len(expected)} exact raw Adaptive; aggregate gate {finding["verdict"]}')
    return int(bool(mismatches))


if __name__ == "__main__":
    sys.exit(main())
