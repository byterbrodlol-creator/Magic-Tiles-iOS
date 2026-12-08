# Vion Studio — v1 (draft)

## UX
Portrait-first four-lane timeline, with later notes above the playhead as in gameplay. Use the existing theme and tile renderer, no extra glass panels. On iPad the selection inspector is on the side. The current difficulty is edited independently. Select or add on the board, drag selected tiles, drag a sustained note's top handle, edit a path using relative lane offsets, and use More for paired variants and group operations. Pinch around the gesture anchor on iOS 17+, around the playhead on iOS 16. The waveform is a cached real audio overview; audio preview uses AVAudioPlayer's clock. A Jack on the same lane in adjacent rows is not a legal chart under the current engine validator; the editor does not weaken the rules.

Undo/redo stores up to 100 chart changes; one drag is one operation. Drafts are keyed by track fingerprint, engine and difficulty, saved atomically after 1.5 s, and recovered when reopening. Save commits a valid map to the existing custom-map store; the original engines are unchanged. Lyrics use the existing LRC/enhanced LRC syntax; line and word tags can be inserted at the current clock. A separate game-play session from the editor, full per-word timeline UI, direct draggable bend nodes, and device performance/accessibility testing remain follow-up work.

## File format
The exported file is a versioned binary container (not ZIP) with no audio transcoding. All new exports use VION0002 and a signed manifest version 2. V1 remains importable as explicitly unsigned legacy data.

| Component | Encoding |
| --- | --- |
| Magic | ASCII VION0002 (8 bytes) |
| Manifest length | UInt32 big-endian (4 bytes) |
| Manifest | UTF-8 JSON, exactly the declared length |
| Audio | Original bytes, manifest.audioBytes (max 100 MiB) |
| Cover | Optional bytes, manifest.coverBytes (max 8 MiB) |
| Public key | SEC1 uncompressed P-256 point, 0x04 || X[32] || Y[32] |
| Signature | ECDSA r[32] || s[32], unsigned big-endian fixed width |
| Checksum | SHA-256 (32 bytes) of everything before it |

Payload P is all bytes from magic through cover. Sign SHA-256(P || publicKey) exactly once with ECDSA P-256 (secp256r1 / prime256v1). Verify the original raw bytes, never reserialize JSON. SHA-256 of the 65-byte public key, lowercase hex, is the author key fingerprint. Trailer is 161 bytes. V1 uses ASCII VION0001, manifest version 1, and only the 32-byte checksum trailer. Reject header/manifest mismatch, invalid checksum, malformed signature, invalid EC point, truncated/oversized payload. Changing v2 to v1 or replacing both key and signature cannot preserve the previous trusted author identity.

Manifest includes title, artist, audio SHA-256 fingerprint, audio extension, duration, BPM, lengths, lyrics, optional theme and one to four valid difficulty charts. Each chart preserves Note fields, optional variable BPM markers and optional provenance. Manifest max 24 MiB. Verify size, header, checksum, signature, audio identity/duration, map geometry and playability before saving. Opening a .vion from Files or using the existing audio import picker imports the track. Audio already present in the library is not overwritten; this version rejects duplicates. Imported charts go into custom-map storage and remain unranked. Selecting an imported track still uses the existing audio preparation pipeline to retain its original analysis and fallback maps; imported maps take precedence. Imported themes can be explicitly saved to Settings.

### Device identity
On iOS generate a P-256 key in Secure Enclave when available; persist its opaque data representation in non-synchronizing ThisDeviceOnly Keychain. When no enclave is available (e.g. simulator), use a software P-256 key stored in ThisDeviceOnly Keychain. On hardware-capable devices enclave errors fail export rather than silently fall back. Keychain errors do not silently regenerate or export unsigned. No embedded shared secret, no network, no server. Signatures are not hardware attestation. Device loss/reinstall or key loss may require re-establishing the author fingerprint.

On Android use AndroidKeyStore with EC secp256r1 and SHA-256 signing, hardware-backed when supported. Java Signature SHA256withECDSA signs the exact concatenated payload and public point; the provider returns ASN.1 DER, convert its positive r/s integers to fixed-width 32-byte big-endian values (strip only leading sign padding, left-pad with zeros). For verification reconstruct the public key from SEC1 coordinates and convert raw r/s back to DER, then verify SHA256withECDSA over the raw signed bytes. Do not hash the bytes first when using SHA256withECDSA. Use the same binary header, trailer and limits. No platform-specific private key data appears in a file. Android app implementation is future work.

### Offline trust
A v2 signature is valid mathematically even when its author is unknown. Show full signer SHA-256 fingerprint, allow explicit pin only after recipient supplies the matching fingerprint obtained independently from the author, and allow revocation. Never pin based on file contents alone. Stored import receipt applies only to original imported file, not subsequent edits. New export is signed by current installation. Unsigned v1 remains untrusted. Cryptographic integrity does not prove that the claimed generator produced the chart; an attacker can sign fabricated content with their own key. Local tile comparison against the currently prepared engine reference is exact after normalization (including timings, lanes, holds, chords and path offsets, ignoring note IDs), and is evidence only of matching tile content, not authorship or historical editing. It does not claim matching older engine revisions. No global rating eligibility is derived from these statuses.

## Provenance
origin = generated/manual/unknown; engine = original engine or null; wasEdited = true/false/null; editCount = count/null; imported = boolean. Old files lacking provenance are unknown. Import alone does not assert manual editing. Once edited, normal Undo/Redo does not clear the edit flag. Explicitly starting a new blank chart or restoring the generator's original chart establishes a new source. Lyrics edits have a separate flag. Provenance is self-reported. Vion v2 signs the claim together with the content, but this does not prove that a generator produced it.

## Validation checklist before merge
- Existing TileRulesTests plus Vion model/tempo/chart comparison; original chart snapshot unchanged. VionSignatureTests uses an independently generated Python/OpenSSL fixture, round-trip verification, checksum recomputation after tampering, malformed/truncated data and unsigned legacy. Test on hardware: persistent Secure Enclave key after restart, signing on device, pin/revoke, and exchange with future Android implementation.
- iOS typecheck/compile and both IPA build manifests; no manual IPA build started.
- On device: 4 lanes, every paired/path variant, multi-select, drag/resize, pinch, undo/redo, validation errors, 100 operations, interrupted audio, autosave recovery, iPad layout, VoiceOver, Reduce Motion, 60/120 fps profiling.
- Export/import with each supported audio extension; tampered digest, truncated payload, oversized payload, invalid chart, unsupported version, mismatched duration, duplicate audio, missing cover; preserve lyrics and word tags; verify imported custom map cannot earn a standard record.
- Verify Files share sheet and Open In association. Only share content you may distribute.
