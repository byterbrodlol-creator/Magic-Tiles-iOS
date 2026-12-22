#!/usr/bin/env python3
"""Stage exact Swift decoder-buffer/accepted-PCM observations for isolated synthetic tests."""
import hashlib
import json
from pathlib import Path
import sys

BASE="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
PHONON_SOURCE="ebbcc1e39b252b3f1a4bb473415b12f34475b9d8a342c71ffbe41d4e34253830"
PAIRS=(
(b"        converter.primeMethod = .none\n", b'''        #if MAGIC_QA_ORTHOGONAL_PHONON_TAP
        NativeOrthogonalPCMTap.formats(source, target, converter)
        #endif
'''),
(b"                    try file.read(into:input,frameCount:min(max(1,requested),input.frameCapacity))\n",b'''                    #if MAGIC_QA_ORTHOGONAL_PHONON_TAP
                    NativeOrthogonalPCMTap.decoded(input)
                    #endif
'''),
(b"                guard ph_push(core,samples,Int32(count))==1 else{throw PhononError.core}\n",b'''                #if MAGIC_QA_ORTHOGONAL_PHONON_TAP
                NativeOrthogonalPCMTap.accepted(samples, count: count)
                #endif
'''),
(b"        if let cachedNotes {\n",b'''        #if MAGIC_QA_ORTHOGONAL_PHONON_TAP
        NativeOrthogonalPCMTap.reachedEndOfStream()
        #endif
''')
)


def sha(blob):
    return hashlib.sha256(blob).hexdigest()


def stage(root, out):
    src=root/'Native'/'PhononAudio.swift'
    original=src.read_bytes()
    assert sha(original)==PHONON_SOURCE, 'Refuse modified or different production PhononAudio.swift'
    modified=original
    for anchor, body in PAIRS:
        assert original.count(anchor)==1 and body not in original,repr(anchor)
        # Mark drained before optional cached model handling; all other observations after normal I/O.
        if anchor.startswith(b"        if let cachedNotes"):
            modified=modified.replace(anchor,body+anchor)
        else:
            modified=modified.replace(anchor,anchor+body)
    reversed_copy=modified
    for _,body in PAIRS:
        assert reversed_copy.count(body)==1
        reversed_copy=reversed_copy.replace(body,b'')
    assert reversed_copy==original
    out.mkdir(parents=True,exist_ok=True)
    (out/'PhononAudio.swift').write_bytes(modified)
    exact_swift=['PhononData.swift','MusicAnalysis.swift','TileRules.swift','ChartDiagnostics.swift','ProgressModels.swift']
    components={str((root/'Native'/f).relative_to(root)):sha((root/'Native'/f).read_bytes()) for f in exact_swift}
    for path in sorted((root/'PhononCore'/'src').glob('*.cpp'))+sorted((root/'PhononCore'/'include').glob('*')):
        if path.is_file():
            components[str(path.relative_to(root))]=sha(path.read_bytes())
    (out/'ios-orthogonal-source-receipt.json').write_text(json.dumps({
        'schema':'native-phonon-orthogonal-source/v1','referenceCommit':BASE,
        'recordedSource':'Native/PhononAudio.swift','recordedSourceSha256':PHONON_SOURCE,
        'stagedCompilerInputSha256':sha(modified),'qaObservationOnly':True,
        'observations':['actual AVAudioFile decoded non-interleaved input','actual converter formats and settings',
                        'accepted mono after native DSP push','converter drained before any final analysis'],
        'exactLinkedComponents':components,
    },indent=2,sort_keys=True)+'\n')

if __name__=='__main__':
    stage(Path(sys.argv[1]),Path(sys.argv[2]))
