#!/usr/bin/env python3
"""Join independently verified native Settings images, UIKit JPEGs and pinned report fields."""
import argparse
import json
from pathlib import Path

from bind_archived_weekly_settings import BASE, FIXTURE, bind
from fixture_alignment import index_png, weekly, weekly_cases
from prepare_weekly_pair import main as prepare
import sys


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ('reference_zip', 'arts_zip', 'swift_fixture', 'workspace'):
        p.add_argument(arg, type=Path)
    p.add_argument('--arts-sha256', required=True)
    args = p.parse_args()
    root = args.workspace
    if root.exists():
        raise ValueError('Pair evidence must start in a fresh directory')
    root.mkdir(parents=True)
    native = root / 'native'
    bind(args.reference_zip, args.arts_zip, args.arts_sha256, native)
    frames, _ = index_png(args.reference_zip, lambda n: n.startswith('weekly/'))
    data = dict(baseline=BASE, weekly_fixture_sha256=FIXTURE, viewport=[1206, 2622], scale=3,
                weekly_profile=dict(user='spectrum', name='Spectrum QA', avatar_seed=50),
                weekly_locale='ru', weekly_weeks=weekly(args.swift_fixture), cases=weekly_cases(frames))
    alignment = root / 'ios-e07a2c2-fixtures.json'
    alignment.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    # GMT, UTC and Etc/UTC are the same fixed time zone. Preserve native metadata
    # independently, and spell the canonical fixture zone for the Android recorder.
    geometry = native / 'weekly-layout-metrics.json'
    building = json.loads(geometry.read_text())
    (root / 'original-ios-layout-metrics.json').write_bytes(geometry.read_bytes())
    if building['timeZone'] in ('Etc/UTC','GMT'):
        building['timeZone'] = 'UTC'
        geometry.write_text(json.dumps(building, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    sys.argv = ['prepare_weekly_pair.py', str(native), str(alignment), str(root / 'pair')]
    prepare()


if __name__ == '__main__':
    main()
