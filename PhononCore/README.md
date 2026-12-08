# Phonon

Adaptive and Phonon are selectable in the regular IPA. Phonon remains experimental pending broader musical and device acceptance. Classic is retained for existing data.

## Generator revision 4

Phonon 2.0 selects timestamped attacks using neighborhood density, dynamics, beat phase and spectral or neural evidence. A bounded beam generates lane sequences and articulations directly from legal moves at each musical event. Measured pitch register, spectral band, hand transitions and recent lane usage guide the search; there are no predefined lane contours. Signed pitch intervals reward melodic motion. The prior phrase, upcoming attack, explicit pauses and board geometry constrain transitions. Rhythm and transposition-invariant signatures recall earlier lane contours. Easy uses shorter and simpler phrases. Hard and Expert add polyphonic rows and more elaborate holds.

Generator revision 2 separates automatic Phonon scores and chart caches. Manual Phonon maps retain their original score key. The analysis cache is versioned independently and existing Basic Pitch evidence is reused. Wire format 2 retains its original geometry schema and adds an optional Phonon revision. Classic is hidden from the selector and an old Classic preference resolves to Adaptive. Both legacy generators and formats remain readable.

## Pipeline

- iOS decodes the original PCM with AVFoundation and converts the analysis stream to mono 22,050 Hz. Audio playback continues to use the original file. The C++17 core consumes bounded blocks and retains short FFT windows plus compact frame features. The iOS analysis bridge supports cancellation, a 45-minute input limit, and one analysis at a time.
- The DSP uses 512- and 2,048-sample Hann STFTs, locally normalized six-band flux, peak picking, median harmonic/percussive masks, chroma and adjacent-block novelty. A local periodicity estimator annotates beats and tentative accented downbeats. Long gaps are explicit silence spans.
- Basic Pitch estimates polyphonic note onsets and sustain locally. Overlapping windows are trimmed before the decoder joins pitch tracks. Fusion combines timestamp evidence, coalesces reflected or sustained detections, and retains exact acoustic times when DSP corroborates model detections. Inference errors produce an explicit DSP fallback. No audio leaves the device.
- The generator uses weighted interval selection, lane costs, phrase memory, deterministic tie-breaking, voiced sustains and polyphonic accents. Revision 4 derives moving holds from continuous dominant-pitch observations: a stable two-semitone direction gives a diagonal, a supported middle reversal gives a zigzag, and missing, flat or inconsistent evidence leaves a straight hold. Pitch samples are annotation-only; analysis revision 3 invalidates old event and chart caches while retaining Basic Pitch predictions. Mixed polyphony and subtle or off-center bends remain conservative limitations. Every row requires a detected event. The guard checks geometry, spacing, holds, double touches, lane bounds and bend speed. Existing renderer geometry bounds sustained Expert density to about 5.3 rows/s before doubles. Existing editor patterns remain available.
- Neural note evidence, event maps and charts use separate versioned cache directories. Audio SHA-256, analysis and model revisions identify analysis. Chart cache identity also includes generator revision, difficulty and seed. Phonon manual charts use their own key and legacy custom maps keep their original keys.
- Preview hosts send a version-2 chart and the existing SHA-256 manifest. The server requires version-2 capability from all room members. Guests validate and install the host chart. Existing Classic and Adaptive matches retain format 1.

## Models and resources

- [Spotify Basic Pitch ICASSP 2022](https://github.com/spotify/basic-pitch/tree/fa5997af0a8210982619003269994a1be25eddf3/basic_pitch/saved_models/icassp_2022) is the implemented model. The checked-in fetch manifest pins source files by commit and SHA-256. The ONNX export is 230,444 bytes and the original Core ML package files total 269,600 bytes before compilation. Native iOS uses the system Core ML framework as an optional backend. The portable core and DSP fallback have no Core ML or ONNX Runtime dependency. The Linux benchmark uses ONNX Runtime 1.23.2. The model's Apache-2.0 license and NOTICE ship in the IPA.
- SwiftF0 is a dominant-pitch candidate. Its smaller ONNX file alone does not provide polyphonic onset information. BeatNet's reference inference combines CRNN predictions with particle filtering or DBN and was assessed for suitability. Dettato publishes an Apache-2.0 multi-stage transcriber and percussion weights, but its upstream CPU results and sample-rate requirements make it a poor fit for this mobile path. No second runtime or unvalidated model is bundled. [SwiftF0](https://github.com/lars76/swift-f0) · [BeatNet](https://github.com/mjhydri/BeatNet) · [Dettato](https://github.com/kobimusic/dettato)
- `Resources/PhononIcon.jpg` is the supplied 1080 × 1080 JPEG, preserved byte-for-byte. The existing asset-copy build puts it in the iOS bundle. The same file is available for future Android resources.

## Reproduce

```sh
cmake -S PhononCore -B /tmp/phonon -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON
cmake --build /tmp/phonon
ctest --test-dir /tmp/phonon --output-on-failure
python -m pip install numpy==2.2.6 onnxruntime==1.23.2
python PhononCore/Models/fetch.py onnx /tmp/phonon-model
python PhononCore/Benchmarks/measure.py --library /tmp/phonon/libphonon.so --model /tmp/phonon-model/nmp.onnx --require-quality --long
```

The benchmark prints event accuracy at ±50 ms, median and 95th-percentile delay, BPM, wall time and chart statistics. Its RSS is the entire Python process and includes ONNX Runtime and PCM. CI also runs the Core ML model through the native audio bridge and compares the existing Adaptive analyzer on the same fixtures.

Linux measurements before the release gate put the synthetic polyphonic case at F1 0.909 DSP-only and 0.957 hybrid. The hybrid result improved recall while increasing that fixture's onset p95 from 11.8 to 19.7 ms. Two unannotated smoke recordings came from the [CC BY 4.0 vocadito dataset](https://zenodo.org/records/5557945). They are not included in the repository or IPA. Detection counts alone do not measure their accuracy.

## Acceptance gaps

The toolchain does not establish quality across representative genres, subjective chart musicality, or performance and thermal behavior on real iPhones. Meter accents and phrase similarity are heuristic. There is no trained vocal or drum classifier. Adjacent jacks remain excluded by the existing board rules, and density targets must respect display geometry. The stable ABI and CMake target can be wrapped by Android JNI; an Android decoder, inference adapter and app integration are still pending. Turn off `PHONON_PREVIEW` to return to the production selection without deleting analysis, maps or records.
