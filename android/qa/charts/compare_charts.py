#!/usr/bin/env python3
"""Fail-closed parity gate for real iOS/Android chart recordings; no resampling or timing epsilon."""
import argparse
import json
from decimal import Decimal, ROUND_HALF_UP
from pathlib import Path
import math
import re
import struct
import sys

REFERENCE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
CASE_ORDER = ("fixture", "ingress", "engine", "difficulty")
ENGINES = {
    "Classic": "legacy-analysis2-rules-e07a2c2",
    "Adaptive": "legacy-analysis2-rules-e07a2c2",
    "Phonon DSP": "phonon-abi2-analysis4-generator5-dsp",
    "Phonon 2": "phonon-abi2-analysis4-generator5-basic-pitch-fa5997af",
    "Phonon 3": "phonon-abi2-analysis4-generator5-demucs-d6fe735f-fp16-78-fusion2-color3",
    "VION": "ios-vion-v2-normalized-e07a2c2",
}
HEX = re.compile(r"[0-9a-f]{64}")
DIFFICULTY = {"Easy": Decimal("0.43"), "Normal": Decimal("0.55"), "Hard": Decimal("0.83"), "Expert": Decimal("1.25")}


def require(assertion, message):
    if not assertion:
        raise ValueError(message)


def json_read(path):
    def object_pairs(pairs):
        data = dict(pairs)
        require(len(data) == len(pairs), "duplicate object key")
        return data

    def reject_constant(s):
        raise ValueError("non-finite number: " + s)

    return json.loads(Path(path).read_text(encoding="utf-8"), parse_float=Decimal,
                      parse_constant=reject_constant, object_pairs_hook=object_pairs)


def hex_digest(s):
    return isinstance(s, str) and HEX.fullmatch(s) is not None


def as_decimal(x):
    require(isinstance(x, (int, Decimal)) and not isinstance(x, bool), "numeric field expected")
    value = Decimal(x)
    require(value.is_finite(), "non-finite decimal")
    return value


def units(x):
    return int((as_decimal(x) * 1_000_000).to_integral_value(rounding=ROUND_HALF_UP))


def float64(x):
    d = float(as_decimal(x))
    require(math.isfinite(d), "outside Float64 range")
    return struct.pack(">d", d).hex()


def note_stream(case):
    notes = case.get("notes")
    require(isinstance(notes, list) and len(notes) <= 120000, "missing/oversized chart")
    exact_legacy = case["engine"] in ("Classic", "Adaptive", "VION")
    previous_time = Decimal(-1)
    seen_ids = set()
    wire_onsets, wire_holds = case.get("onsetUs"), case.get("holdUs")
    require(wire_onsets is None and wire_holds is None or
            all(isinstance(xs, list) and len(xs) == len(notes) and all(type(t) is int for t in xs) for xs in (wire_onsets, wire_holds)),
            "native wire columns absent or shaped differently from events")
    for i, n in enumerate(notes):
        require(isinstance(n, dict), "each note must be an object")
        lane, chord = n.get("lane"), n.get("chord")
        require(type(lane) is int and 0 <= lane < 4 and type(chord) is bool, "invalid lane/chord")
        bends = n.get("bends")
        require(isinstance(bends, list) and (len(bends) == 0 or 2 <= len(bends) <= 64), "invalid bends")
        slide = n.get("slide", 0)
        require(type(slide) is int and abs(slide) <= 3, "invalid legacy slide")
        if slide and not bends:
            bends = [0, slide]
        bend_values = [as_decimal(x) for x in bends]
        require(all(0 <= lane + b <= 3 for b in bend_values), "off-board bend")
        time, hold = as_decimal(n.get("time")), as_decimal(n.get("hold"))
        require(previous_time <= time <= 86400 and 0 <= hold <= 86400 and (hold > 0 or not bends), "unordered or invalid note time")
        previous_time = time
        speed = as_decimal(n.get("scrollSpeed"))
        height = as_decimal(n.get("height"))
        require(speed == DIFFICULTY[case["difficulty"]] and height == Decimal("0.225"), "incorrect speed or tile height")
        note_id = n.get("id")
        require(type(note_id) is int and note_id >= 0 and note_id not in seen_ids, "duplicate or invalid note ID")
        seen_ids.add(note_id)
        ticks = [units(time), units(hold)]
        if not exact_legacy:
            # Decimal JSON renderings need not be exactly tick/10^6; compare the decoded binary64
            # values to the canonical native double conversion and require the packed columns too.
            require(float(time)==ticks[0]/1_000_000 and float(hold)==ticks[1]/1_000_000,
                    "Phonon time not aligned to the native wire")
            require(wire_onsets is None or (wire_onsets[i], wire_holds[i]) == tuple(ticks), "captured wire columns differ")
            for k, tick in zip(("onsetUs", "holdUs"), ticks):
                require(k not in n or type(n[k]) is int and n[k] == tick, "native tick differs from note")
        yield [i, lane, *ticks, chord, [units(x) for x in bend_values],
               [float64(time), float64(hold), [float64(x) for x in bend_values]] if exact_legacy else None]


def read_capture(path, platform):
    data = json_read(path)
    require(data.get("schema") == "magic-chart-capture/v1" and data.get("platform") == platform,
            "expected an actual " + platform + " capture, not a local replay of the other implementation")
    require(data.get("referenceCommit") == REFERENCE, "different pinned iOS reference")
    cases = data.get("cases")
    require(isinstance(cases, list) and 0 < len(cases) <= 500, "no captured cases")
    indexed = {}
    for c in cases:
        key = tuple(c.get(x) for x in CASE_ORDER)
        require(all(isinstance(x, str) and x for x in key), "missing case identity")
        require(key not in indexed, "duplicate case: " + str(key))
        require(c["ingress"] in ("f32-core", "wav-file", "vion-import", "saved-map"), "unsupported ingress")
        require(c["engine"] in ENGINES and c["difficulty"] in DIFFICULTY, "unknown engine/difficulty")
        require(hex_digest(c.get("audioSha256")), "invalid audio digest")
        require(isinstance(c.get("revision"), str) and c["revision"], "missing actual analyzer revision")
        expected_seed = c["audioSha256"][:16] if c["engine"].startswith("Phonon ") else None
        require(c.get("seed") == expected_seed, "seed not tied to exact audio bytes")
        if c["ingress"] in ("vion-import", "saved-map"):
            require(hex_digest(c.get("mapSha256")), "missing authored input map digest")
        if c.get("settings", {}) is None or not isinstance(c.get("settings", {}), dict):
            raise ValueError("invalid settings")
        if c.get("unsupported"):
            require("notes" not in c, "unsupported case cannot claim a chart result")
        else:
            actual=c.get("actualBackend")
            want={"Phonon DSP":{"DSP fallback","DSP"},"Phonon 2":{"Hybrid"},"Phonon 3":{"Phonon 3","Phonon 3 · Stems","Neural separation 3.0"}}.get(c["engine"])
            if want is not None:
                require(isinstance(actual,str) and (actual in want or c["engine"]=="Phonon 3" and actual.startswith("Phonon 3 ")),"capture claims the wrong Phonon backend")
        indexed[key] = c
    return indexed


def receipt(report, field):
    entry=report.get(field)
    if entry is None:
        return None
    require(isinstance(entry,dict) and hex_digest(entry.get("audioSha256")),"invalid VION receipt")
    mode=entry.get("mode")
    require(mode in DIFFICULTY and isinstance(entry.get("lyrics"),str),"invalid VION mode or lyrics")
    notes=list(note_stream({"engine":"VION","difficulty":mode,"notes":entry.get("notes")}))
    tempo=entry.get("tempo")
    require(isinstance(tempo,list) and len(tempo)<=2048,"invalid VION tempo receipt")
    times=[]
    for change in tempo:
        require(isinstance(change,dict),"invalid VION tempo point")
        t,b=as_decimal(change.get("time")),as_decimal(change.get("bpm"))
        require(0<=t<=86400 and 20<=b<=400 and (not times or t>times[-1][0]),"invalid VION tempo values")
        times.append((t,b))
    return {"sha":entry["audioSha256"],"mode":mode,"notes":notes,"lyrics":entry["lyrics"],
            "tempo":[[float64(a),float64(b)] for a,b in times]}


def compare_interchange(ios,android):
    problems=[]
    paths=(("iOS → Android",receipt(ios,"vionExport"),receipt(android,"iosImport")),
           ("Android → iOS",receipt(android,"vionExport"),receipt({"input":next((r for r in ios.get("androidImports",[]) if r.get("filename")=="android-export.vion"),None)},"input")))
    for label,exported,imported in paths:
        if exported is None or imported is None:
            problems.append({"case":label,"reason":"missing independently recorded VION import/export"})
        elif exported!=imported:
            problems.append({"case":label,"reason":"VION audio/map/tempo/lyrics differ","differingFields":[k for k in exported if exported[k]!=imported[k]]})
    return problems


def coverage(manifest, ios, android):
    require(manifest.get("baseline")==REFERENCE and manifest.get("schema")==1,"wrong locked input manifest")
    rows=manifest.get("cases")
    require(isinstance(rows,list) and {r.get("name") for r in rows}=={"stable","changing","swing_and_triplets","polyphonic","polyphonic_stereo_44k","noise"},"incomplete fixture manifest")
    expected={}
    for r in rows:
        name=r["name"]
        for d in DIFFICULTY:
            for e in ("Classic","Adaptive","Phonon DSP","Phonon 2"):
                expected[(name,"wav-file",e,d)]=r["sha256"]
            if name in ("polyphonic","polyphonic_stereo_44k"):
                expected[(name,"wav-file","Phonon 3",d)]=r["sha256"]
            if r.get("raw_sha256"):
                for e in ("Classic","Adaptive"):
                    expected[(name,"f32-core",e,d)]=r["raw_sha256"]
    misses=[]
    for key,sha in expected.items():
        if any(c.get(key,{}).get("audioSha256")!=sha for c in (ios,android)):
            misses.append({"case":" / ".join(key),"reason":"required input byte digest missing or different"})
    return misses


def compare(ios, android):
    bad = []
    for key in sorted(ios.keys() | android.keys()):
        one, two = ios.get(key), android.get(key)
        name = " / ".join(key)
        if one is None or two is None:
            bad.append({"case": name, "reason": "missing " + ("iOS" if one is None else "Android") + " capture"})
            continue
        differences = {}
        for field in ("audioSha256", "mapSha256", "seed", "settings"):
            a = one.get(field, {} if field == "settings" else None)
            b = two.get(field, {} if field == "settings" else None)
            if a != b:
                differences[field] = [a, b]
        if differences:
            bad.append({"case": name, "reason": "different input", "differences": differences})
            continue
        if one.get("unsupported") or two.get("unsupported"):
            bad.append({"case": name, "reason": "unsupported (not a pass)", "ios": one.get("unsupported"), "android": two.get("unsupported")})
            continue
        left, right = list(note_stream(one)), list(note_stream(two))
        revisions = [one["revision"], two["revision"]]
        if revisions != [ENGINES[key[2]]] * 2:
            bad.append({"case": name, "reason": "analyzer/generator revisions differ from the pinned contract", "expected": ENGINES[key[2]], "revisions": revisions})
        if left != right:
            first = next((i for i, (a, b) in enumerate(zip(left, right)) if a != b), min(len(left), len(right)))
            bad.append({"case": name, "reason": "different event stream", "index": first,
                        "iosCount": len(left), "androidCount": len(right),
                        "ios": left[first] if first < len(left) else None,
                        "android": right[first] if first < len(right) else None})
    return {"verdict": "MISMATCH" if bad else "EXACT", "caseCount": len(ios.keys() | android.keys()), "issues": bad}


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--ios", required=True); args.add_argument("--android", required=True)
    args.add_argument("--output", type=Path)
    args.add_argument("--manifest", required=True, help="the hash-checked synthetic corpus inputs.json")
    args.add_argument("--engine-only", action="store_true", help="compare generated engine outputs alone (do not claim VION verification)")
    parsed = args.parse_args()
    try:
        ios,android=read_capture(parsed.ios,"ios"),read_capture(parsed.android,"android")
        result = compare(ios,android)
        result["issues"].extend(coverage(json_read(parsed.manifest),ios,android))
        result["interchangeChecked"] = not parsed.engine_only
        if not parsed.engine_only:
            result["issues"].extend(compare_interchange(json_read(parsed.ios),json_read(parsed.android)))
        if result["issues"]: result["verdict"]="MISMATCH"
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser_error = {"verdict": "INVALID", "error": str(exc)}
        print(json.dumps(parser_error), file=sys.stderr)
        return 2
    result_json = json.dumps(result, indent=2, default=str) + "\n"
    if parsed.output:
        parsed.output.write_text(result_json, encoding="utf-8")
    print(result_json, end="")
    return 0 if result["verdict"] == "EXACT" else 1


if __name__ == "__main__":
    sys.exit(main())
