#!/usr/bin/env python3
"""Reject wrong-theme/duplicated compositor frames before the unchanged exact comparison."""
from hashlib import sha256
import json
from pathlib import Path
import sys

from PIL import Image


THEMES = {'Spectrum': (0, (17, 19, 16, 255)), 'iOS 18': (1, (0, 0, 0, 255)), 'iOS 26': (2, (9, 9, 13, 255))}


def verify(spec, android):
    report = json.loads((android/'capture.json').read_text())
    cases = spec['cases']
    by_id = {c['id']:c for c in report['cases']}
    if len(cases) != 3 or len(by_id) != 3 or len(report['cases']) != 3 or set(by_id) != {c['id'] for c in cases}:
        raise ValueError('Missing or repeated closed Settings theme')
    seen=set()
    for key in cases:
        cid, look = key['id'], key['theme']
        c=by_id[cid]
        if c['theme'] != look or len(c['frames']) != 1:
            raise ValueError(f'{cid} has wrong capture identity')
        x,y = key['owned'][0]+4,key['owned'][1]+4
        ordinal,rgba = THEMES[look]
        expected = f'{rgba[3]:02x}{rgba[0]:02x}{rgba[1]:02x}{rgba[2]:02x}'
        witness=c['presentation_witness']
        if (witness['selected'],witness['x'],witness['y'],witness['argb']) != (ordinal,x,y,expected):
            raise ValueError(f'{cid} missing real Android presentation witness')
        frame=c['frames'][0]
        if frame['png'] != f'{cid}.png':
            raise ValueError(f'{cid} unexpected PNG file')
        filename=android/frame['png']
        digest=sha256(filename.read_bytes()).hexdigest()
        if digest != frame['sha256'] or digest in seen:
            raise ValueError(f'{cid} repeated/changed compositor frame')
        seen.add(digest)
        with Image.open(filename) as image:
            if image.format != 'PNG' or image.size != tuple(spec['viewport']) or image.convert('RGBA').getpixel((x,y)) != rgba:
                raise ValueError(f'{cid} recorded Android pixels do not depict the expected appearance')
    print('All three Android photos have distinct bytes and independently witnessed production palette.')


if __name__ == '__main__':
    spec,android=map(Path,sys.argv[1:])
    verify(json.loads(spec.read_text()),android)
