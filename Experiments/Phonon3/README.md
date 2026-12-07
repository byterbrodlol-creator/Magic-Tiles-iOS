# Phonon 3.0 — Neural Music Separation (development)

Status: experimental separator and native stem-to-chart integration, bundled in the current preview IPA. Phonon 2.0 and Adaptive solo paths remain unchanged; Ensemble requires Phonon 3 on iOS 17 or later. No model or songs are stored in Git; CI downloads and validates the model before packaging. This remains a preview feature and should not be treated as a stable production release until real-device tests pass.

The adapter uses the HTDemucs v4 Core ML conversion at https://github.com/dexxdean/htdemucs-coreml/tree/d6fe735f2c485f88cce9db123f4bacc3a9d3f02a, with FP16 weights, 7.8 s segments, 44.1 kHz stereo input and four output groups (vocals, drums, bass, other). The upstream converter requires iOS 17 / macOS 14; iOS 16 must retain the existing hybrid analyzer. CPU+GPU avoids assuming ANE support. The 200 MB target is not yet a measured package size.

## Reproduce

On Linux or macOS:
```sh
swiftc -O Experiments/Phonon3/StemWindow.swift Experiments/Phonon3/StemWindowTests.swift -o /tmp/stem-test
/tmp/stem-test
```

On macOS 14+ with Xcode and Python 3.11:
```sh
bash Experiments/Phonon3/prepare-model.sh /tmp/phonon3-model
xcrun swiftc -typecheck Experiments/Phonon3/StemWindow.swift Experiments/Phonon3/DemucsInference.swift
```

The conversion downloads official Demucs weights via the pinned demucs package. Review conversion validation output; the upstream script may skip validation and a successful exit alone is insufficient. Verify against original PyTorch, real recordings, check output order and silent stems before production. Model conversion and native validation are now scheduled by the standalone Phonon 3 model validation workflow on pushes to this directory. The workflow must succeed before claiming successful inference.

The Swift adapter decodes bounded stereo blocks, uses a fixed model window and linear overlap crossfade, emits eight planar channels with no full-song buffers, supports cancellation between chunks and reports progress. Its scheduler was tested with an identity predictor for every length 0–128 and malformed predictions on Linux. This does not test neural inference.

## Remaining production gates

1. Convert and independently validate the model against official PyTorch; record exact artifact hashes, licenses, compiled and IPA sizes. Compare separation and timing on licensed reference stems. Measure real iPhone peak RAM, thermal state, runtime, cancellation, short/long/mono/stereo input. Do not label fallback as neural separation.
2. Connect emitted stems to the existing CPhonon DSP + Basic Pitch pipeline (22,050 Hz resampling with verified latency, no whole-song RAM). Persist versioned compact events per stem; remove temporary audio and retain old chart/score keys. Cross-stem leakage suppression and a fused solo map must pass timing and chart quality gates. Preserve Adaptive, geometry and original playback.
3. Ensemble for 2–4 users: host generates role-specific maps, maps remain distinct, assign active stems and balance difficulty. Every client hears original song and validates audio/role chart hashes before starting. Authoritative server sums scores, tracks shared combo with ordered judgements, and ends the match once on any miss. No continues. Test duplicates, late messages, disconnect, simultaneous miss and compatibility with other modes. No audio sent to a separation service.
4. Bundle only validated model and licenses, add a native integration smoke test to existing CI, guard iOS 16 fallback, version bump from latest main, publish only after checks succeed. No release from this experimental commit.

Licenses: official Demucs and conversion notices included alongside this document. The conversion script remains upstream; no third-party weights are currently redistributed.

## Native instrument pipeline and CI

StemAnalysis streams four stereo stems into temporary CAF files, closes the model before sequentially calling the existing Basic Pitch + DSP analyzer for each active stem, and removes all temporary data on success or error. Its experimental duration cap is ten minutes. It returns compact instrument event maps, not saved audio, and can generate distinct or combined charts with the existing geometry guard. Combined charts currently remove per-stem silence annotations rather than implement cross-stem leakage suppression. This is not yet a production fusion algorithm or a network mode.

The separate macOS Actions workflow converts the actual weights, independently compares Core ML with the original PyTorch model on synthetic audio and silence (preliminary RMS thresholds), compiles the native integration and tests two or more playable instrument maps. It uploads the validated compiled model only if all steps pass. The model size and runtime are measured on the runner, not on an iPhone. No new IPA is released by this workflow. The 200 MB package goal, musical separation quality, memory/thermal limits and Ensemble networking still need validation.

## Phonon 3 preview integration

The standalone validation run 47804785256 succeeded on macOS: compiled model 276232 KiB; three active and playable instrument charts on a 9.8-second synthetic fixture, 12.34 seconds reported by the native test. This is not a real iPhone benchmark. The regular IPA workflow now requires the reusable validation workflow and bundles the resulting model. Native/PhononV3.swift preserves the original mixture timeline, augments corroborated attacks with stem evidence, caches compact maps and explicitly falls back to 2.0 on unsupported systems or failed analysis. Solo and multiplayer host generation use this path. Ensemble supports 2–4 players with one distinct role chart per player. Whole stems are balanced by playable note count; when fewer stems are active than players, the busiest charts are split into non-overlapping note-row streams while simultaneous chord rows stay together. If the song has too few playable rows to create a distinct chart for everyone, preparation fails instead of duplicating a map. Every client hears the original song and loads only its assigned chart. The installed model alone exceeds 200 MiB; compressed IPA size is measured during packaging. Existing maps are retained and p3 chart scores receive separate identities.

## Vocal-assisted lyrics

The production lyric editor can isolate the vocals locally with the same bundled Demucs model, then pass the temporary, timeline-preserving stereo file to the existing on-device Speech recognizer. The original lyrics remain the source of truth for alignment. An empty editor can request a timestamped draft, filtering low-confidence segments and requiring manual Save. No cloud recognition is enabled. On unsupported systems the original mix is used and identified; the temporary stem is deleted. This path is not a dedicated singing ASR model; recognition depends on language availability and recording quality.
