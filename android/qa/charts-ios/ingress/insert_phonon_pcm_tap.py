#!/usr/bin/env python3
"""Stage a QA-only post-push observation of the exact 0.45.12 Swift converter path."""
import hashlib
import json
from pathlib import Path
import sys

BASE="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
PHONON_SOURCE="ebbcc1e39b252b3f1a4bb473415b12f34475b9d8a342c71ffbe41d4e34253830"
ANCHOR=b'                guard ph_push(core,samples,Int32(count))==1 else{throw PhononError.core}\n'
BODY=b'''                #if MAGIC_QA_PHONON_PCM_TAP
                NativePhononPCMTap.observe(samples, count: count, rate: sampleRate)
                #endif
'''


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def stage(root, out):
    src=root/'Native'/'PhononAudio.swift'
    original=src.read_bytes()
    assert sha(original)==PHONON_SOURCE, 'Refuse modified or different production PhononAudio.swift'
    assert original.count(ANCHOR)==1, 'Expected exactly one successful native streaming push seam'
    modified=original.replace(ANCHOR,ANCHOR+BODY)
    assert modified.replace(BODY,b'')==original
    out.mkdir(parents=True,exist_ok=True)
    (out/'PhononAudio.swift').write_bytes(modified)
    exact_swift=['PhononData.swift','MusicAnalysis.swift','TileRules.swift','ChartDiagnostics.swift','ProgressModels.swift']
    components={str((root/'Native'/f).relative_to(root)):sha((root/'Native'/f).read_bytes()) for f in exact_swift}
    for path in sorted((root/'PhononCore'/'src').glob('*.cpp'))+sorted((root/'PhononCore'/'include').glob('*')):
        if path.is_file():
            components[str(path.relative_to(root))]=sha(path.read_bytes())
    (out/'ios-phonon-source-receipt.json').write_text(json.dumps({
        'schema':'native-phonon-ingress-source/v1','referenceCommit':BASE,
        'recordedSource':'Native/PhononAudio.swift','recordedSourceSha256':PHONON_SOURCE,
        'stagedCompilerInputSha256':sha(modified),'qaObservationOnly':True,
        'insertionPoint':'after production ph_push accepts exact AVAudioConverter output and before optional inference/next converter buffer',
        'exactLinkedComponents':components,
    },indent=2,sort_keys=True)+'\n')

if __name__=='__main__':
    stage(Path(sys.argv[1]),Path(sys.argv[2]))
