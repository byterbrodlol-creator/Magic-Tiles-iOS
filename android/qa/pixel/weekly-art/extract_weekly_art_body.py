#!/usr/bin/env python3
"""Stage the byte-identical pinned Swift UIKit JPEG renderer, not a reconstruction."""
import hashlib
import json
from pathlib import Path
import sys

SWIFT = 'f79b9f8c0462791c63eaa9718f1b9af315a7a3a46ea10f140bbca13f1a9fd76e'
FIXTURE = '14d1274a8f34b31a658640cde839c4031abf6ca63f91e56cec9a54f1cf2bc3c1'


def hexdigest(b):
    return hashlib.sha256(b).hexdigest()


def main():
    source, weekly, out = map(Path,sys.argv[1:])
    swift, input_data=source.read_bytes(),weekly.read_bytes()
    if hexdigest(swift)!=SWIFT or hexdigest(input_data)!=FIXTURE:
        raise SystemExit('Neither changed generator nor changed fixture may be paired')
    start=b'    static func art(_ seed: Int) -> Data? {\n'
    end=b'\n\n    static func make() throws -> [SpectrumWeek] {'
    assert swift.count(start)==swift.count(end)==1
    fragment=swift[swift.index(start):swift.index(end,swift.index(start))]
    assert fragment.endswith(b'\n    }')
    seeds=set([50])
    for line in input_data.decode().splitlines():
        bits=line.split('|')
        if bits[0] in ('track','artist','album'):
            assert len(bits)==12
            seeds.add(int(bits[2]))
    values=sorted(seeds)
    assert 0<=min(values)<=max(values)<=100 and len(values)==len(set(values))
    generation = (b'import UIKit\nenum LiteralPinnedWeeklyArtwork {\n'+fragment+b'\n'+
                  ('    static let seeds: [Int] = '+ str(values)+'\n').encode()+b'}\n')
    out.mkdir(parents=True,exist_ok=True)
    (out/'LiteralPinnedWeeklyArtwork.swift').write_bytes(generation)
    (out/'art-source-provenance.json').write_text(json.dumps({
        'schema':'weekly-native-byte-provenance/v1','sourceCommit':'e07a2c285e634eeea2bf9cfe3c03776a412dbaa0',
        'sourceFile':'Tests/WeeklyVisualFixture.swift','swiftSourceSha256':SWIFT,'weeklyFixtureSha256':FIXTURE,
        'bodySha256':hexdigest(fragment),'generatedLibrarySourceSha256':hexdigest(generation),'seeds':values,
        'mode':'pinned Swift UIKit JPEG renderer body bytes copied unmodified; no screenshot crops or approximation'
    },indent=2)+'\n')
    print('Exact Swift function staged with',len(values),'native JPEG targets')
if __name__=='__main__':
    main()
