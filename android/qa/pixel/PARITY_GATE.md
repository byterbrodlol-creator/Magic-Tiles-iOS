# Release evidence for exact app-owned UI/motion parity

**Goal:** exact result, not “close enough.” An installed APK, tests, and independent screen examples do not establish parity. The Linux environment here cannot produce a genuine iOS Simulator capture. These QA tools are isolated drafts (not published, not yet integrated or run cross-platform). The visual comparator has four local synthetic regression tests. The iOS capture script has shell syntax verification, not simulator execution.

## Start with a matched reference, not the existing screenshot sets

- Authoritative native iOS baseline: `e07a2c285e634eeea2bf9cfe3c03776a412dbaa0` / 0.45.12; see the native repo scripts at that SHA. The private design index references an older revision and the guideline/Swift examples distinguish illustrative values. Use those as the design contract/index, and use current baseline Swift for exact calculations, assets and state. No private attachment is needed in CI.
- Existing actual iOS Weekly previews are 1206×2622, while recent native Android screenshots are 1080×2400 and use different seeded state. **Never rescale those screenshots into an “exact” comparison.**
- The current [official GitHub macOS 26 ARM runner inventory](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) lists Xcode 26.6 and iOS 26.5. The [exact published device logs](https://github.com/byterbrodlol-creator/Magic-Tiles-iOS/actions/runs/50790873842/job/156757093009) show iPhone 17 Pro using Simulator iOS 26.5, arm64, Xcode 26.6 at `/Applications/Xcode_26.6.app`; the [Weekly job](https://github.com/byterbrodlol-creator/Magic-Tiles-iOS/actions/runs/50790873842/job/156757092177) uses the same device UDID and image. Use `runs-on: macos-26` (ARM64 per [GitHub announcement](https://blog.github.com/changelog/2025-09-11-actions-macos-26-image-now-in-public-preview/)) with `capture_ios_reference.sh`, no fallback to “newest available.” Record the exact runtime **version and build**, device ID/type, Xcode build, runner image and capture version; fail on a missing runtime/pair. Xcode SDK version is not the Simulator runtime version.
- The actual iPhone 17 Pro Simulator PNG headers for all 120 native Weekly/music frames confirm 1206×2622. At 3× this is 402×874 pt. Validate this against actual Simulator PNG and device bounds; match Android with `adb shell wm size 1206x2622` and `adb shell wm density 480` on a disposable Android 15/16 AVD. Keep 1.0 font scale, dark mode and matching orientation. Do not compare simulated hardware screenshot after cropping arbitrarily to a convenient view.
- Record actual iOS safe-area insets in the fixture, and inject equivalent **test presentation window metrics** inside the Android harness. Keep app-owned gradients, dock, scrims, live avatar, blur and drawing under status/nav in scope by capturing an app-owned canvas or Android/iOS compositor app layer without the OS glyph layer. If using a full screenshot, declare a fixed owned rectangle in advance only where OS-owned surface prevents capture; never mask app-owned regions to turn a failure green. System permission UI, keyboard, notification shade and lock screen are separate native action/legibility checks, not cross-OS pixel identity.
- Pair exact same dry fixtures: app language `ru` and separately `en`, UTC, calendar/week key, synthetic listening log from `Tests/WeeklyFixture.txt`, exact avatar/art/render dimensions and assets, consent flags, seed, fixed wall/audio playhead, loading/cancel sequence, dark mode, Reduced Motion, no online account. Build one canonical fixture/state manifest and fingerprint it. iOS-only fixture source draws its sample art; export that synthetic art once to containers for Android without substituting a similar prompt image. Test code may seed recognizably synthetic data but must call the actual app views, state and drawing pipeline. Never put screenshots behind tappable overlays or publish debug test entry points.
- Color transforms: the static verifier converts tagged PNG colors into sRGB (same profile/intent) but never rescales. Require both captures to explicitly attest sRGB for untagged images; if either surface is untagged but its actual compositor space is unknown, fail evidence preparation and capture an explicitly tagged app-owned surface instead. Preserve RGBA alpha contract; screens should be composited/opaque. Compare zero channel difference by placement for every included pixel.

## Current reproducible iOS endpoints

In a clean checkout pinned to the baseline on the runner above:

```bash
bash capture_ios_reference.sh /path/to/clean/e07a2c2-checkout /tmp/ios-weekly-reference
```

The existing native `WeeklyVisualFixture` builds via `Scripts/spectrum-visual-capture.sh build`, then `Scripts/weekly-capture.sh` handshakes each real screenshot. The isolated wrapper creates/deletes only its disposable Simulator, emits 81 `ru` endpoint previews for Spectrum / iOS 18 / iOS 26 and 15 1080×1920 story exports, and inventories/hash-checks them. The 81 are static fixture endpoints (motion intentionally disabled). They are not a substitute for the real animated transition captures below. Release workflow is **not** invoked. Use a CI job with `permissions: contents: read`, `persist-credentials: false`, and no production credentials/services.

## Motion gate: shared temporal contract

1. Build debug-only pairs for actual implementations: instrument WeeklyPull and Android recap frame state with an injectable monotonic frame clock, the animation consumer with normal playback, and an event drive path using the same real tap/drag handlers. Pin frame boundaries at 60 and 120 Hz scene time, integer µs relative to real gesture/tap dispatch. Export marker or state plus PNG on a precise phase barrier. Do not compare arbitrary phone screen recording frames from unrelated clocks or edit the report subtree to match screenshots.
2. Stage cases: rest → start, 1st changed frame, a frame at every 16⅔ ms or 8⅓ ms, stable completion. Use a `t_us=0` marker even for instantaneous Reduced Motion cases and capture stable 1st/last frame and lifecycle trace. Replay up/down drag above, below and at thresholds, partial drag release, interruption/rapid reopen, close using the bottom handle and native accessibility target, background while dragging, rotation, and repeated theme changes. Absolute thresholds are checked against Swift (WeeklyReveal at this SHA has an analytic critically damped integration with 380 ms open, 460 ms open for glass, and 250 ms close bases, dynamic frequency and reference 59/60pt gesture rules; those duration bases are not arbitrary Android tweens or guaranteed last-frame times).
3. For each frame compare same production state/render and record geometry/opacity/progress for handle, grip/icon/text, measured sheet edge, original avatar/hero, background glow and label baselines. This helps locate failures even when compositors differ. Avatar must always be present with one logical hero, only the cover/motion layers move; underlying layout/avatar identity is unchanged. Check no persisted glow or occluding layer after close. The regular Apple player seek rail stays stable during vertical gestures; Wave supports its genuine waveform. Check Telegram restrained progress/moving control on real synthetic download phases rather than fake elapsed percentages. For game and library ports also cover Spectrum sweep waiting/ready, 4-layer/compositor timing, slant indicator shape and stable font baselines; scenario list must explicitly cover every app-owned surface and transition. Validate in-motion full-frame rendering separately from animation timing/endpoints.
4. After deterministic comparisons, record real 60/120 Hz runs and app-owned frame-timing logs (Perfetto/System Trace and Instruments/Core Animation on Android/iOS), no software fallbacks claimed equivalent. Validate frame cadence, actual touch/release interruption, cancelled flows, Focus/TalkBack/VoiceOver and active Background restrictions. Controls must remain callable; screen pixels alone cannot prove gesture behavior.
5. The strict gate is expected to be red until rendering matches. Native text engines and licensed typefaces can differ. Do not redistribute proprietary system fonts or insist Android copies OS-owned chrome. Use assets or fonts actually licensed for both app builds, or explain exactly which pixels cannot be verified/reproduced. There is no percentage threshold that silently downgrades the requirement.

## Pixel verifier manifest exchange

`pixel_gate.py SPEC IOS_CAPTURE_DIR ANDROID_CAPTURE_DIR RESULT_DIR` consumes strict JSON `capture.json` in each capture directory and checks exact coverage, revisions/assets/state and timestamps. Do not feed smoke captures directly. Each run gets a new empty output directory. Output: full case metrics, image diffs and diagnostic masks for the first 12 differing frames of each case. Exit 0 exact for the **listed** scope; 1 differing pixels; 2 missing/invalid evidence. Passing a small scope does not certify anything not in the case manifest.

Spec fields:
```text
schema=1, ios_baseline=<40 hex>, fixture_sha256=<64 hex>, locale, timezone,
scale=3, viewport=[1206,2622],
cases=[{id, theme, state_sha256, reduced_motion, owned:[l,t,r,b],
        time_us:[0] or [-16667,0,16667,...], minimum_distinct:<1 or 2+>}]
```
Capture manifest fields:
```text
schema=1, platform=ios|android, commit=<40 hex>, fixture_sha256=<64 hex>,
locale, timezone, scale, viewport, os_build, device, renderer,
unprofiled_color_space=sRGB,
cases=[{id, theme, state_sha256, reduced_motion,
        frames:[{t_us, png:<relative lossless file>, sha256:<64 hex>}]}]
```
Keep exact artifact SHA/runner metadata and actual motion logs alongside each bundle. For single capture references we know the state/bar scope from source, but these still need paired Android fixture injection and approved case manifests before applying the gate.
