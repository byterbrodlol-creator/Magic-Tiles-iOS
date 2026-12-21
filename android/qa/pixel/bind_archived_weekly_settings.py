#!/usr/bin/env python3
"""Pair archived native compositor PNGs with freshly emitted, source-exact native fixture bytes."""
import argparse
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from zipfile import ZipFile

from PIL import Image

BASE='e07a2c285e634eeea2bf9cfe3c03776a412dbaa0'
REFERENCE_SHA='348e81d4657a63cbe822e3e41c43ed646fa2f9d05c3c3c8e106c27231112e17c'
SWIFT='f79b9f8c0462791c63eaa9718f1b9af315a7a3a46ea10f140bbca13f1a9fd76e'
FIXTURE='14d1274a8f34b31a658640cde839c4031abf6ca63f91e56cec9a54f1cf2bc3c1'


def hexdigest(b):
    return sha256(b).hexdigest()


def write_json(path,value):
    path.write_text(json.dumps(value,indent=2,ensure_ascii=False)+'\n')


def bind(native_zip,art_zip,art_sha,dest):
    assert not dest.exists() or not any(dest.iterdir()),'Output must be empty'
    assert hexdigest(native_zip.read_bytes())==REFERENCE_SHA,'Wrong native archived capture 17433389236'
    assert hexdigest(art_zip.read_bytes())==art_sha,'Wrong actual hosted iOS fixture asset export'
    with ZipFile(native_zip) as full, ZipFile(art_zip) as az:
        assert len(set(full.namelist()))==len(full.namelist()) and len(set(az.namelist()))==len(az.namelist())
        checksum={line.split()[1]:line.split()[0] for line in az.read('SHA256SUMS').decode().splitlines()}
        def get(name):
            body=az.read(name)
            assert name in checksum and hexdigest(body)==checksum[name],name
            return body
        d=json.loads(get('art-source-provenance.json'))
        assert d['sourceCommit']==BASE and d['swiftSourceSha256']==SWIFT and d['weeklyFixtureSha256']==FIXTURE
        assert d['seeds']==list(range(16))+[30,31,32,33,50]
        metrics=json.loads(get('weekly-layout-metrics.json'))
        assert (metrics['width'],metrics['height'],metrics['scale'])==(402,874,3)
        assert '26.5' in metrics['os'] and '23F77' in metrics['os'] and metrics['timeZone'] in ('Etc/UTC','UTC','GMT')
        path='weekly-native-art'
        art_hash=json.loads(get(path+'/art-digests.json'))
        assert set(art_hash)=={f'weekly-art-{x}.jpg' for x in d['seeds']}
        prospective={}
        for name,value in sorted(art_hash.items()):
            b=get(path+'/'+name)
            assert hexdigest(b)==value,name
            with Image.open(BytesIO(b)) as img:
                assert img.format=='JPEG' and img.size==(480,480),name
            prospective[name]=b
        frames=[]
        for theme in ('spectrum','classic','liquid'):
            raw=full.read(f'weekly/iphone/{theme}/settings.png')
            with Image.open(BytesIO(raw)) as im:
                assert im.format=='PNG' and im.size==(1206,2622)
                assert im.info.get('icc_profile') or 'srgb' in im.info
            local=f'ios-04512-{theme}-settings.png'
            prospective[local]=raw
            frames.append(dict(name=f'{theme}/settings',png=local,sha256=hexdigest(raw)))
        (dest/path).mkdir(parents=True)
        for name,b in prospective.items():
            (dest/(path if name.endswith('.jpg') else '.')/name).write_bytes(b)
        write_json(dest/'weekly-layout-metrics.json',metrics)
        write_json(dest/path/'art-digests.json',art_hash)
        write_json(dest/'reference-inventory.json',dict(commit=BASE,device='iPhone 17 Pro',locale='ru',
                   viewport=[1206,2622],frames=frames,exactNativeScreenshots={'run':50790873842,'artifact':17433389236,'zipSha256':REFERENCE_SHA},
                   exactNativeArt={'zipSha256':art_sha,'provenance':d},
                   comparisonScope='3 closed Settings endpoints only; original untouched compositor captures plus separately executed identical pinned native UIKit asset generator. Fresh geometry on matching simulator. No motion or Android pair yet.'))
        print('Native three-case Settings input prepared; no pixel or motion claim.')


def main():
    c=argparse.ArgumentParser(description=__doc__)
    for name in ('native','art','output'): c.add_argument(name,type=Path)
    c.add_argument('--ios-art-artifact-sha256',required=True)
    a=c.parse_args()
    bind(a.native,a.art,a.ios_art_artifact_sha256,a.output)

if __name__=='__main__':
    main()
