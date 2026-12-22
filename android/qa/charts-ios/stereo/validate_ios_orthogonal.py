#!/usr/bin/env python3
"""Verify a native ingress-only trace, including each decoded channel vs exact PCM16 arithmetic."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import wave
import zipfile

BASE='e07a2c285e634eeea2bf9cfe3c03776a412dbaa0'
FIXTURE_SHA='a56f6cd3a4385f8aea00e234d226381379bc675798bf4c8978ee56e13c3b123c'
SWIFT='ebbcc1e39b252b3f1a4bb473415b12f34475b9d8a342c71ffbe41d4e34253830'


def digest(b):
    return hashlib.sha256(b).hexdigest()


def validate(native, zip_sha, inputs, out):
    assert digest(native.read_bytes())==zip_sha
    with zipfile.ZipFile(native) as z:
        assert len(set(z.namelist()))==len(z.namelist())
        checksum={line.split()[1]:line.split()[0] for line in z.read('SHA256SUMS').decode().splitlines()}
        def get(name):
            body=z.read(name)
            assert digest(body)==checksum[name],name
            return body

        raw_manifest=get('inputs.json')
        assert raw_manifest==(inputs/'inputs.json').read_bytes() and digest(raw_manifest)==FIXTURE_SHA
        exact={r['name']:r for r in json.loads(raw_manifest)['cases']}
        r=json.loads(get('ios-orthogonal-ingress.json'))
        assert r['referenceCommit']==BASE and r['platform']=='ios' and '23F77' in r['os']
        assert r['schema']=='magic-phonon-orthogonal-native-ingress/v1' and r['endian']=='little' and r['sampleFormat']=='Float32'
        assert (r['abi'],r['analysisRevision'],r['generatorRevision'])==(2,4,5)
        s=json.loads(get('ios-orthogonal-source-receipt.json'))
        assert s['referenceCommit']==BASE and s['recordedSourceSha256']==SWIFT and s['qaObservationOnly'] is True
        assert {c['fixture'] for c in r['candidates']}==set(exact) and len(r['candidates'])==3
        checked={}
        for c in r['candidates']:
            key=c['fixture']; x=exact[key]
            assert x['file']==key+'.wav' and digest((inputs/x['file']).read_bytes())==x['sha256']==c['audioSha256']
            assert x['seed_hex']==c['seed'] and c['role']==x['role']
            assert c['converterFullyDrained'] is True
            assert (c['declaredRate'],c['declaredChannels'],c['declaredFrames'])==(x['sample_rate'],x['channels'],x['frames'])
            assert c['sourceFormat']['rate']==x['sample_rate'] and c['sourceFormat']['channels']==2 and c['sourceFormat']['interleaved'] is False
            assert c['fedFormat']['rate']==22050 and c['fedFormat']['channels']==1 and c['fedFormat']['interleaved'] is False
            with wave.open(str(inputs/x['file']),'rb') as w:
                assert (w.getframerate(),w.getnchannels(),w.getnframes(),w.getsampwidth())==(x['sample_rate'],2,x['frames'],2)
                raw=w.readframes(x['frames'])
            assert digest(raw)==x['pcm16_sha256']
            expected_l,expected_r=bytearray(),bytearray()
            for l,y in struct.iter_unpack('<hh',raw):
                expected_l.extend(struct.pack('<f',l/32768))
                expected_r.extend(struct.pack('<f',y/32768))
            observed={}
            for field,suffix in [('sourceLeft','source-left'),('sourceRight','source-right'),('acceptedMono','accepted-mono')]:
                leaf=c[field];name=f'{key}.{suffix}.f32le'
                assert name==leaf['name'] and len(leaf['sha256'])==64
                actual=get(name)
                assert len(actual)==leaf['frames']*4 and digest(actual)==leaf['sha256']
                assert all((u&0x7f800000)!=0x7f800000 for (u,) in struct.iter_unpack('<I',actual))
                observed[field]=actual
            assert sum(c['sourceChunkFrameCounts'])==c['sourceLeft']['frames']==c['sourceRight']['frames']==x['frames']
            assert sum(c['acceptedChunkFrameCounts'])==c['acceptedMono']['frames']
            assert all(0<n<=8192 for n in c['sourceChunkFrameCounts']+c['acceptedChunkFrameCounts'])
            checked[key]=dict(role=c['role'],input=x['sha256'],nativeSourceFmt=c['sourceFormat'],nativeOutputFmt=c['fedFormat'],
                        bitsExactlyPCM16FloatConversion={'L':bytes(expected_l)==observed['sourceLeft'],'R':bytes(expected_r)==observed['sourceRight']},
                        nativeAcceptedFrames=c['acceptedMono']['frames'],nativeAcceptedHash=c['acceptedMono']['sha256'],
                        sourceChunks=c['sourceChunkFrameCounts'],nativeAcceptedChunks=c['acceptedChunkFrameCounts'],
                        nativeOutcome=c['engineOutcome'],nativeError=c.get('nativeEngineError'),
                        nativeEventCount=c.get('nativeEventCount'),converterQuality=c['converterQuality'],
                        converterPrimeMethod=c['converterPrimeMethod'])
        result=dict(schema='magic-orthogonal-ios-observed/v1',referenceCommit=BASE,artifactSha256=zip_sha,fixtureSha256=FIXTURE_SHA,
                    verifiedActualNativeTrace=True,expectedPCM16DirectDecodeAllExact=
                        all(v for p in checked.values() for v in p['bitsExactlyPCM16FloatConversion'].values()),
                    scope='Actual iOS decoded channels and drained converter output; not chart or Android parity.',fixtures=checked)
        out.write_text(json.dumps(result,indent=2,ensure_ascii=False)+'\n')
        print({k:v for k,v in result.items() if k!='fixtures'})
        for k,v in checked.items():print(k,v['bitsExactlyPCM16FloatConversion'],v['nativeAcceptedFrames'],v['converterQuality'],v['converterPrimeMethod'],v['nativeEventCount'],v['nativeError'])

def main():
    c=argparse.ArgumentParser(description=__doc__)
    c.add_argument('native',type=Path);c.add_argument('zip_sha')
    c.add_argument('inputs',type=Path);c.add_argument('output',type=Path)
    p=c.parse_args()
    validate(p.native,p.zip_sha,p.inputs,p.output)

if __name__=='__main__':
    main()
