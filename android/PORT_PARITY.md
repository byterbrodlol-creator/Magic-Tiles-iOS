# Magic Tiles: Android parity acceptance

**Reference:** iOS main `e07a2c285e634eeea2bf9cfe3c03776a412dbaa0`
(native v0.45.12); the app is a rhythm game **and** a music player. The goal is a
native Android app, not an embedded copy of the iOS UI. An APK, successful build,
or passing smoke suite alone does **not** establish feature or visual parity.

## What the automated gates actually check

- `python3 android/qa/parity_inventory.py --list` maps every current `Native/**/*.swift` file to
  one of the families below. It fails on an unmapped file or a missing key adjunct, including
  the server protocol, Phonon library and two localization catalogs.
- The **Native Android APK and device checks** workflow builds the real `:app`, runs JVM tests
  and lint, and verifies the APK signature. It uploads **Magic-Tiles-Android-debug** (APK +
  SHA-256). This is a debug signature, not a Play production signature. Different CI runs
  can have different debug signing keys.
- The **offline-device** job installs those exact bytes on a fresh Android 15 phone emulator
  with network disabled. It starts the public launcher activity, skips onboarding, opens game
  and music mode, imports a generated WAV via the system document picker, checks playback in
  the Android media session, checks Wave’s no-discovery state rather than treating the saved song as a new suggestion, visits player and settings, opens/closes the recap in Spectrum,
  iOS 18 and iOS 26, and starts a fresh process. It saves actual device PNGs and a
  SHA-bound `smoke.json` in **android-native-ui-captures**; if a control, launch or capture
  fails, it reports failure and collects the last screen/hierarchy/crash buffer where possible.
  It cannot certify frame pacing, every track control, data parity, signed-in features, or fidelity to iOS.
- The instrumentation fixture additionally exercises library and playback Android APIs against that same installed APK. The workflow retains its actual runner output, fails on failure/crash, and rejects a zero-test run.
- Local device reproduction: build `:app:assembleDebug` from `android/`, boot a **fresh disposable
  emulator** (the script refuses a device already containing the app), then from repository root run
  `ANDROID_SERIAL=emulator-5554 python3 android/qa/device_smoke.py android/app/build/outputs/apk/debug/app-debug.apk /tmp/magic-tiles-captures`.
  It will turn on airplane mode on that emulator. Do not use a personal device.
- When reporting, cite exact Android commit/APK SHA, emulator or device model, OS, locale, checks
  actually run and any missing provider configuration. Do not infer completion from file names.
  An iOS-only service, entitlement or API needs an identified Android equivalent or an explicit limit.

## Acceptance matrix

All rows are **release criteria**, not an assertion that the current build has met them.
Use authorized synthetic media, local fixtures and test accounts. No production service
should be contacted by CI. Compare screenshots to the matching iOS entry point with the
same playback state and fixture; a launch or a single empty-state screenshot is insufficient.

| Family | Reference behavior to reproduce | Evidence required beyond launch |
|---|---|---|
| Startup & modes | Seven-step onboarding (language, welcome, account, profile, engine, appearance, ready); skip, tips and replay; saved startup mode, game ⇄ music. | Clean and returning user in English and Russian; rotation and cold process restore; tests that game and player never play simultaneously. |
| Presentation & access | Spectrum/Apple 18/Apple 26 music looks; game Spectrum/Legacy and custom/adaptive themes; transitions, safe insets, TalkBack, large text, reduced movement/haptics, English/Russian plurals. | Small and large screens, gesture and button navigation; screen reader traversal; captured motion, not just endpoint PNGs; focus/Back on modal close. |
| Accounts & social | Optional accounts; profile appearance/avatar/photo, stats and recovery; visitors, friend requests, blocks, notifications and game invites. | Separate test identities against isolated service, session restore/logout/recovery, invitations and offline/error paths. |
| Local library & artists | Files/SAF audio imports, metadata/fingerprints and deduplication, favorites, playlist/folder ordering, album/artist pages and artist imports, edits/cover/lyrics/recognition, delete/restore. | Generated local audio with tags/art/LRC, duplicate, corrupt and missing files; reorder and restart, rename, delete, deny document permission. |
| Player | Native decoding and media session, queue, shuffle modes, repeat, sleep, playback speed/seek where supported, crossfade, volume/route interruptions; vinyl/Apple controls and lyrics/motion cover. | Listen to a real local fixture, seek/pause/resume and change tracks from lock screen/headset; queue restored; verify correct LRC line; horizontal seek without waveform reveal in Apple looks; background and notification permission handling. OS lock screen is not pixel-identical. |
| Weekly Spectrum | On-device listened-time/statistics history; selectable weeks, charts/ring/table, trends, top lists and sort/expand, heatmap, skips, personal report, five stories/PNG export, settings; opening handle/avatar and clean closing in all themes. | Explicit active-play vs pause/seek/overlap fixtures, week/time-zone boundary, no history and populated history, real PNG sharing, gesture/rotation and animation interruption. |
| Online catalogs | Audius and JioSaavn catalog semantics, independent source failures, previews vs downloadable originals. Internet Archive rights/credit, stream vs permitted gameplay import, lyrics matching. | Stub requests, pagination/download cancellation, restricted or unmatched audio remains unavailable, credit survives import. |
| Telegram | TDLib user session/auth, bot selection, searches, chat results, files, album and playlist collections, per-item and aggregate progress, retries/cancellation and durable import. | Test account and authorized audio or a deterministic adapter fixture; empty/partial/duplicate collection, clean logout and restart. Search success is not a download test. |
| Wave | Mood/taste profile and exclusions, source discovery, Telegram import, local listening evidence and feedback, anti-repetition, MusicBrainz enrichment/ListenBrainz signals with privacy settings, history/timeline and separate palette. | Frozen catalogs and play history, deterministic ranking fixtures, no known/disliked duplicates, no-network path; verify with both privacy settings. |
| Cloud | Per-slot Drive/Dropbox/Yandex OAuth, MEGA session/MFA, Nextcloud/WebDAV, S3/R2 and system folder access; range streaming, original vs compact/pinned storage; upload, cache, backup/versioned selective restore/device sync. | Provider-specific registered Android callbacks/test accounts; two slots for same provider; denied/expired auth; range failures, offline pin and cache pressure; pre-restore safety copy and conflicting edits. iCloud Drive has no native Android equivalent: document any user-selected provider/folder alternative. |
| Charting & Phonon | Classic/Adaptive and Phonon core, revisioned analysis/cache, Basic Pitch and optional neural separation/stem path, difficulty/seed, cancellation/progress, device CPU/thermal limits. | Given the same PCM/stems and settings compare deterministic events, geometry, silence and fallback; run portable core vectors and actual ARM Android decoding; measure latency/duration. Do not claim neural parity from a timed/randomized chart. |
| Solo rhythm | Audio clock, four lanes, touch/hold/moving paths, chords, difficulty/speed, calibration, countdown, pause/resume, misses/shields/combo/score and results, custom game themes. | Generated deterministic song plus same time-stamped inputs, verify scoring and hold paths; real low/normal/high-refresh handsets for multi-touch latency, interruption and haptics. |
| Multiplayer | Create/join, room/track picker, 2–4 users, Score Battle/Accuracy Battle/Survival/Ensemble, clock calibration, ready/start, verified chart/audio exchange, relay/RTC fallback, disconnection/results/rematch. | Isolated test deployment, two Android devices and a mixed iOS/Android pair. Exercise host change, dropped socket, interrupted transfer, retry/timeout, peer opt-out; do not infer working network play from a room UI. |
| Progress | Score and accuracy, last played, achievements/stars/crowns, XP/level, personal/global track statistics, idempotent multi-device merges; listening statistics remain independent from game statistics. | Replay identical iOS score fixtures, provide negative/duplicate/partial records, verify custom games cannot affect ranked records. |
| Vion Studio & exchange | Four-lane timeline, drag/resize/path/group ops, waveform/audio clock, LRC, transactional drafts, undo/redo, validation; versioned VION import/export, signed author identity and opt-in trust. | Edit, kill/recover, reopen and play a map. Exchange files with iOS, including legacy and signed fixtures using platform keystore/standard verification; reject invalid files and preserve library entries; no ranked eligibility for custom maps. |

Source-level expectations can be inspected with `parity_inventory.py --list`. Detailed iOS scenarios:
[weekly](../docs/Weekly-Spectrum.md), [offline player](../docs/OFFLINE_PLAYER.md),
[Wave](../docs/Wave.md), [cloud](../docs/CloudMusic.md), [Vion](../docs/VION_STUDIO.md),
[Phonon](../PhononCore/README.md), [multiplayer](../MultiplayerServer/README.md).

### Physical playback and timing

Use the [dedicated handset checklist](qa/PLAYBACK_PHYSICAL.md) with synthetic
music and lyrics. Route-specific timing stores an offset only for an
identifiable output; the legacy global offset remains for unidentified
devices. Disconnect/stop during a tap-to-click trial invalidates its samples.
The metronome and route detection are not verified by a JVM unit test.

### Wave-specific verification

The public Wave screen uses the selected, verified Telegram music bot. Read-only history,
automatic bot queries/posts, MusicBrainz lookups and ListenBrainz neighbors have distinct
controls, off initially. The JVM suite exercises 11 offline cases (catalog identities, hard
exclusions, heard-interval accounting, duration, mood, three-artist readiness, query validation, temporary feedback,
arm-budgeted Thompson exploration, measured acoustic features on synthetic PCM and curated recording coverage). It does not certify external provider replies on a phone.
The implementation currently does not reproduce the entire iOS adaptive policy: optional Phonon stem/tempo-cache enrichment, debug replay and the complete session-neighbor/time-of-day adjustments still need cross-platform fixtures. Android's system transport/lock screen is an
equivalent integration, not the iOS visual asset.

### Cross-platform packet tests and build variants

`qa/check_match_bridge.py` compares the Android data-channel implementation with the
iOS asset byte for byte except for the platform callback. The mixed-bridge Node fixture
negotiates two local native WebRTC peers, transfers checksummed chunks and reconnects
halfway; protocol and relay tests also verify role maps, scoring and stale windows. This
is a local fixture, not a sign-in or a cross-device match. A restricted environment may
not be able to establish peer sockets; a failure of both unchanged and mixed bridge
fixtures is not passing evidence.

The standard workflow APK does not contain the optional HTDemucs asset. The manually
dispatched extended build verifies and bundles it, then applies the same runtime
memory, ABI and storage checks. An unsupported-device or model-missing Android test
skip is not a Phonon 3 pass. Standard tests still verify the Phonon 2 fallback.

### Verification boundaries for the Android preview

- The Android app's debug package and separate instrumentation package compile. The
  extended package can bundle the pinned Phonon 3 model. Model presence, runtime memory
  availability and real Android-device inference are three different checks.
- Artist album import is a two-confirmation, exact-edition path (canonical preview,
  then a request to the selected authorized Telegram bot). Native Audius and Internet
  Archive transport checks stream/import rights independently. JioSaavn remains an
  official-site handoff because the iOS metadata route is not a verified public native API.
- An iOS archive and Android history/replica support overlapping portable data, not
  platform authorizations. Account tokens, Apple-only iCloud storage, OS transport
  artwork policy and protected catalog data cannot be silently copied between them.
- Direct MEGA sign-in stays disabled in all packages pending a reviewed secure native
  transport; user-selected Android Files folders remain an alternative. An ARM64 native
  link or successful JNI verification does not establish credential safety. The recipe
  only stages verified upstream source archives and never adds a legacy SDK to an APK.
- The release checklist still requires real Android↔iPhone rooms, authorized provider
  registrations/test identities, and visual/accessibility testing on devices. GitHub's
  offline launcher/Android fixtures and the mixed WebRTC test are necessary but not a
  substitute. Use synthetic media for public screenshots and never upload actual account,
  library or listening-history data to the repository.

### Offline library acceptance fixture

Gradle runs `android/qa/make_library_fixture.py` to generate an original
1.2-second sine recording (ID3 title/artist/album, Unicode timed text and embedded
24×24 artwork) and a UTF-16 LRC document. Build hosts need Python 3 and FFmpeg
with libmp3lame for these test-only assets; media is not checked in or bundled
in the app APK. CI runs `LocalAudioAcceptanceTest` on its offline Android APK. The test passes the documents via a
private FileProvider content URI, exercising the same ContentResolver boundary
as SAF. It checks metadata and artwork extraction, embedded and separately
selected LRC timing, unchanged originals, idempotent byte-identical import,
reacquisition after a missing private copy, retention of edits/favorites and
playlist membership, and no committed rows or staged bytes for missing, empty,
or corrupt documents. `LyricDocumentTest` covers the deterministic text parsing
independently. These fixtures do not certify every codec, document provider,
or external media service.
