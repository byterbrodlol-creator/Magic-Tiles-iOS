#!/usr/bin/env python3
"""Describe exact WAV Adaptive results, never replacing the strict cross-engine release gate."""
from hashlib import sha256
from pathlib import Path
import collections
import json
import math
import struct
import sys
import wave

import compare_charts as gate


def expected_pcm(p):
    # The scoped WAV corpus is signed PCM16. Emulate the exact pinned Swift
    # AVAudioFile Float32 channel average and ChartService's ordered Float32 boxcar.
    f32 = lambda v: struct.unpack('<f', struct.pack('<f', v))[0]
    source, grouped = sha256(), sha256()
    with wave.open(str(p), 'rb') as w:
        channels, rate, count = w.getnchannels(), w.getframerate(), w.getnframes()
        gate.require(channels in (1, 2) and w.getsampwidth() == 2, 'Probe corpus must be PCM16 mono or stereo')
        packet = w.readframes(count)
    divisor = max(1, math.floor(rate / 22050.0 + .5))
    n = 0
    acc = 0.0
    for frame in struct.iter_unpack('<' + 'h' * channels, packet):
        mono = 0.0
        for v in frame:
            mono = f32(mono + f32(v / 32768))
        mono = f32(mono / channels)
        source.update(struct.pack('<f', mono))
        acc = f32(acc + mono)
        n += 1
        if n == divisor:
            grouped.update(struct.pack('<f', f32(acc / n)))
            n, acc = 0, 0.0
    if n:
        grouped.update(struct.pack('<f', f32(acc / n)))
    return dict(inputRate=rate, inputChannels=channels, sourceFrames=count, sourceMonoF32Sha256=source.hexdigest(),
                analysisRate=rate / divisor, analysisFrames=(count + divisor - 1) // divisor, analysisF32Sha256=grouped.hexdigest())


def main():
    indir, ios, android, report = map(Path, sys.argv[1:])
    manifest = gate.json_read(indir / 'inputs.json')
    gate.require(manifest['baseline'] == gate.REFERENCE, 'Wrong pinned inputs')
    expected = {(c['name'], 'wav-file', 'Adaptive', d): c['sha256'] for c in manifest['cases'] for d in gate.DIFFICULTY}
    gate.require(len(expected) == 24, 'Expected exactly 24 known WAV cases')
    native = {k:c for k,c in gate.read_capture(ios,'ios').items() if k[1:3] == ('wav-file','Adaptive')}
    got = gate.read_capture(android, 'android')
    gate.require(native.keys() == got.keys() == expected.keys(), 'Expected each of the 24 exact WAV cases')
    for key, digest in expected.items():
        gate.require(native[key]['audioSha256'] == got[key]['audioSha256'] == digest, f'{key}: different WAV bytes')
        gate.require('unsupported' not in got[key] and 'unsupported' not in native[key], f'{key}: expected executed engines')
    decoder = gate.json_read(android)['decodedIngress']
    gate.require(len(decoder) == len(manifest['cases']) == len({row['fixture'] for row in decoder}), 'Missing or repeated MediaCodec PCM receipt')
    gate.require({r['fixture'] for r in decoder} == {c['name'] for c in manifest['cases']}, 'PCM receipts are from wrong cases')
    shapes = []
    for row in decoder:
        name = row['fixture']
        file = indir / (name + '.wav')
        gate.require(sha256(file.read_bytes()).hexdigest() == row['audioSha256'] == expected[(name,'wav-file','Adaptive','Easy')], 'PCM trace not tied to exact WAV')
        shape = expected_pcm(file)
        gaps = {k:dict(expectedFromSwiftRules=v,observedOnAndroid=row.get(k)) for k,v in shape.items() if v != row.get(k)}
        shapes.append(dict(fixture=name,expected=shape,observed=row,differentFields=gaps))
    diff = gate.compare(native,got)
    notes = [i for i in diff['issues'] if i['reason'] == 'different event stream']
    note_count = collections.Counter(k[0] for k,r in got.items() if list(gate.note_stream(native[k])) == list(gate.note_stream(r)))
    result = dict(probe='actual installed Android MediaCodec vs native iOS WAV Adaptive only; no Phonon, Classic, or general engine/WAV claims',
                  strictExistingGate=diff['verdict'], strictIssues=diff['issues'], comparedCases=len(expected),
                  exactNoteStreams=len(expected)-len(notes), exactByFixture=dict(note_count),
                  matchedPCMReceipts=sum(not s['differentFields'] for s in shapes), decoderShape=shapes,
                  pcmScope='Observed Android mono and analysis-rate bytes vs independent expected PCM16 derived from pinned Swift channel/grouping rules; iOS recorder emits actual chart notes, not a byte dump of decoded PCM.')
    report.write_text(json.dumps(result,indent=2,default=str)+'\n')
    print(f"{result['exactNoteStreams']}/{len(expected)} exact note streams; {result['matchedPCMReceipts']}/{len(shapes)} PCM receipts; strict {diff['verdict']}")
    return int(bool(notes) or any(r['differentFields'] for r in shapes))


if __name__ == '__main__':
    sys.exit(main())
