# Vion Studio — v1 (draft)

## UX
Portrait-first four-lane timeline, with later notes above the playhead as in gameplay. Use the existing theme and tile renderer, no extra glass panels. On iPad the selection inspector is on the side. The current difficulty is edited independently. Select or add on the board, drag selected tiles, drag a sustained note's top handle, edit a path using relative lane offsets, and use More for paired variants and group operations. Pinch around the gesture anchor on iOS 17+, around the playhead on iOS 16. The waveform is a cached real audio overview; audio preview uses AVAudioPlayer's clock. A Jack on the same lane in adjacent rows is not a legal chart under the current engine validator; the editor does not weaken the rules.

Undo/redo stores up to 100 chart changes; one drag is one operation. Drafts are keyed by track fingerprint, engine and difficulty, saved atomically after 1.5 s, and recovered when reopening. Save commits a valid map to the existing custom-map store; the original engines are unchanged. Lyrics use the existing LRC/enhanced LRC syntax; line and word tags can be inserted at the current clock. A separate game-play session from the editor, full per-word timeline UI, direct draggable bend nodes, and device performance/accessibility testing remain follow-up work.

## File format
The exported file is a versioned binary container (not ZIP) with no audio transcoding:
- ASCII VION0001 (8 bytes)
- UInt32 big-endian JSON manifest length
- UTF-8 JSON manifest
- original audio bytes (max 100 MiB)
- optional cover (max 8 MiB)
- SHA-256 digest (32 bytes) of all preceding bytes

Manifest v1 includes title, artist, audio SHA-256 fingerprint, audio extension, duration, BPM, lengths, lyrics, optional theme and one to four valid difficulty charts. Each chart preserves the original Note fields, optional variable BPM markers and optional provenance. Manifest max 24 MiB. No archive extraction, paths, or executable content; verify size, header, digest, audio identity/duration, map geometry and playability before saving. Opening a .vion from Files or using the existing audio import picker imports the track. Audio already present in the library is not overwritten; this version rejects duplicates. Imported charts go into custom-map storage and remain unranked. Selecting an imported track still uses the existing audio preparation pipeline to retain its original analysis and fallback maps; imported maps take precedence. Imported themes can be explicitly saved to Settings.

## Provenance
origin = generated/manual/unknown; engine = original engine or null; wasEdited = true/false/null; editCount = count/null; imported = boolean. Old files lacking provenance are unknown. Import alone does not assert manual editing. Once edited, normal Undo/Redo does not clear the edit flag. Explicitly starting a new blank chart or restoring the generator's original chart establishes a new source. Lyrics edits have a separate flag. The package checksum detects corruption, not malicious tampering: provenance is self-reported, not a server signature.

## Validation checklist before merge
- Existing TileRulesTests plus Vion model/tempo round trips; original chart snapshot unchanged.
- iOS typecheck/compile and both IPA build manifests; no manual IPA build started.
- On device: 4 lanes, every paired/path variant, multi-select, drag/resize, pinch, undo/redo, validation errors, 100 operations, interrupted audio, autosave recovery, iPad layout, VoiceOver, Reduce Motion, 60/120 fps profiling.
- Export/import with each supported audio extension; tampered digest, truncated payload, oversized payload, invalid chart, unsupported version, mismatched duration, duplicate audio, missing cover; preserve lyrics and word tags; verify imported custom map cannot earn a standard record.
- Verify Files share sheet and Open In association. Only share content you may distribute.
