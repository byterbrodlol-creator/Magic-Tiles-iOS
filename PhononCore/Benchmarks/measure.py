"""Measure the same C++ core with DSP only and official Basic Pitch ONNX."""
import argparse
import ctypes as C
import json
from pathlib import Path
import resource
import subprocess
import time

import numpy as np

RATE = 22050
WINDOW = 43844
HOP = 36164
TRIM_PCM = 3840


class Event(C.Structure):
    _fields_ = [
        ("time", C.c_int64), ("duration", C.c_int64),
        ("intensity", C.c_float), ("confidence", C.c_float),
        ("importance", C.c_float), ("phase", C.c_float),
        ("kind", C.c_int32), ("pitch", C.c_int32), ("band", C.c_int32),
        ("section", C.c_int32), ("motif", C.c_int32),
        ("sources", C.c_uint32), ("voices", C.c_uint32),
    ]


class Options(C.Structure):
    _fields_ = [("level", C.c_int32), ("speed", C.c_double),
                ("height", C.c_double), ("seed", C.c_uint64)]


class NoteV1(C.Structure):
    _fields_ = [("time", C.c_int64), ("hold", C.c_int64),
                ("lane", C.c_int32), ("chord", C.c_int32), ("count", C.c_int32),
                ("bend1", C.c_int32), ("bend2", C.c_int32), ("bend3", C.c_int32)]


class NoteV2(C.Structure):
    _fields_ = NoteV1._fields_ + [("bend4", C.c_int32), ("bend5", C.c_int32),
                                  ("bend6", C.c_int32), ("bend7", C.c_int32)]


def library(path):
    dll = C.CDLL(str(path.resolve()))
    ptr = C.POINTER(C.c_float)
    # The archived baseline uses ABI 1; each library must use its own stride.
    dll.ph_abi_version.argtypes = []
    dll.ph_abi_version.restype = C.c_int32
    abi = dll.ph_abi_version()
    note_types = {1: NoteV1, 2: NoteV2}
    if abi not in note_types:
        raise RuntimeError(f"Unsupported Phonon ABI {abi}: {path}")
    Note = note_types[abi]
    dll.note_type = Note
    dll.ph_create.restype = C.c_void_p
    dll.ph_destroy.argtypes = [C.c_void_p]
    dll.ph_push.argtypes = [C.c_void_p, ptr, C.c_int32]
    dll.ph_add_prediction.argtypes = [C.c_void_p, C.c_int64, ptr, ptr]
    dll.ph_finish.argtypes = [C.c_void_p]
    dll.ph_copy_events.argtypes = [C.c_void_p, C.POINTER(Event), C.c_int32]
    dll.ph_copy_predictions.argtypes = [C.c_void_p, C.POINTER(Event), C.c_int32]
    dll.ph_bpm.argtypes = [C.c_void_p]
    dll.ph_bpm.restype = C.c_double
    dll.ph_chart.argtypes = [C.POINTER(Event), C.c_int32, C.c_int64, Options, C.POINTER(Note), C.c_int32]
    dll.ph_validate.argtypes = [C.POINTER(Note), C.c_int32, C.c_int64, Options]
    return dll, ptr


def analyze(dll, ptr, audio, model):
    handle = dll.ph_create()
    start = time.perf_counter()
    try:
        for i in range(0, len(audio), 8192):
            block = audio[i:i+8192]
            assert dll.ph_push(handle, block.ctypes.data_as(ptr), len(block))
        if model:
            for i in range(-TRIM_PCM, len(audio), HOP):
                if i + TRIM_PCM >= len(audio):
                    break
                x = np.zeros((1, WINDOW, 1), np.float32)
                block = audio[max(i, 0):min(i+WINDOW, len(audio))]
                begin = max(0, -i)
                x[0, begin:begin+len(block), 0] = block
                onset, notes = model.run(["StatefulPartitionedCall:2", "StatefulPartitionedCall:1"],
                                         {"serving_default_input_2:0": x})
                assert dll.ph_add_prediction(handle, i, onset.ctypes.data_as(ptr), notes.ctypes.data_as(ptr))
        assert dll.ph_finish(handle)
        events = (Event*dll.ph_copy_events(handle, None, 0))()
        dll.ph_copy_events(handle, events, len(events))
        neural_count = dll.ph_copy_predictions(handle, None, 0)
        bpm = dll.ph_bpm(handle)
    finally:
        dll.ph_destroy(handle)
    elapsed = time.perf_counter()-start
    duration = int(len(audio)*1_000_000/RATE)
    Note = dll.note_type
    charts = []
    for level, speed in enumerate([.43, .55, .83, 1.25]):
        options = Options(level, speed, .225, 42)
        count = dll.ph_chart(events, len(events), duration, options, None, 0)
        assert count >= 0
        notes = (Note*count)()
        assert dll.ph_chart(events, len(events), duration, options, notes, count) == count
        other = (Note*count)()
        assert dll.ph_chart(events, len(events), duration, options, other, count) == count
        assert bytes(notes) == bytes(other)
        assert dll.ph_validate(notes, count, duration, options)
        attacks = {e.time for e in events if 0 <= e.kind <= 4}
        assert all(n.time in attacks for n in notes)
        assert not any(e.time <= n.time < e.time+e.duration for e in events if e.kind == 9 for n in notes)
        rows = [n for n in notes if not n.chord or n.lane<2]
        lanes = [n.lane for n in rows]
        motifs = [tuple(lanes[i:i+4]) for i in range(len(lanes)-3)]
        repeats = sum(a==b for a,b in zip(motifs,motifs[4:]))
        density = [sum(i*4_000_000 <= n.time < (i+1)*4_000_000 for n in notes)
                   for i in range((duration+3_999_999)//4_000_000)]
        charts.append({
            "distinct_four_lane_sequences": len(set(motifs)),
            "consecutive_repeated_four_lane_sequences":repeats,
            "tiles_per_four_seconds":density,
            "tiles": count, "holds": sum(n.hold > 0 for n in notes),
            "zigzags": sum(n.count > 2 for n in notes),
            "double_zigzag_rows": sum(n.chord and n.count > 2 for n in rows),
            "longest_zigzag_seconds": max((n.hold/1_000_000 for n in notes if n.count > 2), default=0),
            "max_zigzag_points": max((n.count for n in notes), default=0),
            "doubles": sum(n.chord for n in notes)//2,
            "lane_counts": [sum(n.lane == lane for n in notes) for lane in range(4)],
        })
    return events, {"seconds":round(elapsed, 3), "bpm":round(bpm, 2),
                    "model_notes":neural_count, "charts":charts}


def fixtures():
    random = np.random.default_rng(42)
    for name, times in [
        ("stable", np.arange(.5, 12, .5)),
        ("changing", np.r_[np.arange(.4, 5, .47), np.arange(5.2, 11, .38)]),
        ("swing_and_triplets", np.sort(np.r_[np.arange(.45, 7, .5), np.arange(.78, 7, .5),
                                             8+np.arange(12)*.165])),
    ]:
        audio = np.zeros(13*RATE, np.float32)
        t = np.arange(1000)/RATE
        for i, at in enumerate(times):
            offset = round(at*RATE)
            amplitude = [.07, .16, .64, .29][i%4]
            beat = amplitude*np.exp(-124*t)*(np.cos(2*np.pi*(78 if i%2 else 215)*t)+
                                             .23*random.normal(0, 1, len(t)))
            audio[offset:offset+len(t)] += beat
            delayed = offset+round(.071*RATE)
            audio[delayed:delayed+len(t)] += beat*.07
        yield name, audio, list(times)
    audio = np.zeros(12*RATE, np.float32)
    rows = [(.37, 45, .68), (1.11, 57, 1.8), (1.54, 69, .41),
            (2.12, 72, .67), (3.17, 74, 1.2), (3.17, 65, .56),
            (4.38, 48, 1.4), (4.69, 63, .62), (5.03, 67, 1.11),
            (6.28, 52, .66), (7.07, 71, 2), (8.31, 70, .69), (9.74, 64, .62)]
    for i, (start, midi, duration) in enumerate(rows):
        offset = round(start*RATE)
        t = np.arange(round(duration*RATE))/RATE
        hz = 440*2**((midi-69)/12)
        signal = sum(np.sin(2*np.pi*hz*h*t)/h**1.65 for h in range(1, 5))
        envelope = np.minimum.reduce([t/(.055 if i%3 else .01), (duration-t)/.16, np.ones_like(t)])
        audio[offset:offset+len(t)] += (.17 if i%4 else .075)*envelope*signal
    yield "polyphonic", audio, sorted({start for start, _, _ in rows})
    yield "noise", np.float32(random.normal(0, .000025, 3*RATE)), []


def scores(events, expected):
    attacks = [e.time/1e6 for e in events if 0 <= e.kind <= 4]
    errors = []
    missed = 0
    used = set()
    for target in expected:
        eligible = [(abs(a-target), i) for i,a in enumerate(attacks) if i not in used and abs(a-target) <= .050]
        if eligible:
            error, i = min(eligible)
            used.add(i)
            errors.append(error*1000)
        else:
            missed += 1
    tp = len(errors)
    return {
        "attacks":len(attacks), "missed":missed, "false_positives":len(attacks)-tp,
        "true_positives":tp, "f1":round((2*tp)/(len(attacks)+len(expected)), 3) if attacks or expected else 1,
        "p50_ms":round(float(np.median(errors)), 2) if errors else None,
        "p95_ms":round(float(np.percentile(errors, 95)), 2) if errors else None,
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--library", type=Path, required=True)
    p.add_argument("--model", type=Path)
    p.add_argument("--baseline", type=Path)
    p.add_argument("--audio", type=Path, action="append", default=[])
    p.add_argument("--long", action="store_true")
    p.add_argument("--fixtures", type=Path)
    p.add_argument("--require-quality", action="store_true")
    args = p.parse_args()
    dll, ptr = library(args.library)
    preset = [("dsp", None)]
    if args.model:
        import onnxruntime as ort
        options = ort.SessionOptions()
        options.intra_op_num_threads = 1
        options.inter_op_num_threads = 1
        preset.append(("hybrid", ort.InferenceSession(str(args.model), options, providers=["CPUExecutionProvider"])))
    baseline = library(args.baseline) if args.baseline else None
    testcases = list(fixtures())
    if args.long:
        testcases.append(("180s", np.resize(testcases[3][1], RATE*180), None))
    for file in args.audio:
        raw = subprocess.check_output(["ffmpeg","-v","error","-i",str(file),"-ac","1","-ar",str(RATE),"-f","f32le","-"])
        testcases.append((file.stem, np.frombuffer(raw, np.float32), None))
    output = {}
    for name, audio, truth in testcases:
        if args.fixtures:
            args.fixtures.mkdir(parents=True, exist_ok=True)
            audio.tofile(args.fixtures/f"{name}.f32")
            if truth is not None:
                (args.fixtures/f"{name}.json").write_text(json.dumps(truth))
        output[name] = {}
        for tag, model in preset:
            events, report = analyze(dll, ptr, audio, model)
            if truth is not None:
                report.update(scores(events, truth))
            else:
                report["attacks"] = sum(0 <= e.kind <= 4 for e in events)
            output[name][tag] = report
            if baseline and tag=="hybrid":
                old_events, old_report = analyze(*baseline,audio,model)
                old_report.update(scores(old_events,truth) if truth is not None else
                                  {"attacks":sum(0 <= e.kind <= 4 for e in old_events)})
                output[name]["phonon1"] = old_report
    print(json.dumps({"cases":output,"process_peak_rss":resource.getrusage(resource.RUSAGE_SELF).ru_maxrss}, indent=2))
    if args.require_quality:
        for name in ("stable", "changing", "swing_and_triplets", "polyphonic"):
            measured = output[name]["hybrid"]
            assert measured["f1"] >= .90, (name, measured)
            assert measured["p50_ms"] <= 20 and measured["p95_ms"] <= 50, (name, measured)
        assert abs(output["stable"]["hybrid"]["bpm"]-120)/120 <= .02
        assert output["polyphonic"]["hybrid"]["f1"] > output["polyphonic"]["dsp"]["f1"]
        assert output["noise"]["hybrid"]["attacks"] == 0


if __name__ == "__main__":
    main()
