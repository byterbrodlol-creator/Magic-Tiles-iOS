# Weekly Spectrum Android parity checks

Swift reference: release `0.45.12` (`e07a2c2`), particularly `Native/Weekly/WeeklyReveal.swift`, `WeeklyDays.swift`, `WeeklyTop.swift`, `WeeklyHours.swift`, `WeeklySkipSummary.swift` and the story scene/export files.

- JVM `WeeklyHistoryTest`: real rounding and session aggregation, late metadata percentage, midnight/DST, no paused/seek time, weighted skip timing, ascending/descending tie handling and interruptible reveal thresholds.
- Android `WeeklyReportUiTest`: compiled production report composables with two invented tracks and two fixed weeks. Verifies movement/+100% compare and its absence when disabled (Spectrum); simultaneous ranking columns, detail-day bars, busiest hour, skip-time/completion values and sorting (iOS 18); common day selection across graphs, explicit accessible hourly navigation (iOS 26). Verifies five different PNGs from the actual story renderer, each 1080×1920, without any real cover, profile or export destination.
- JVM `WeeklyRevealStateTest`: rapid reopen, presentation continuity of interrupted commands, Back ownership until fully closed, and stale pointer release after Back.
- Android `WeeklyRevealUiTest`: actual Settings composables with an invented profile; tap and real drag, Back during open and close for all three appearances, re-open while closing, no missing avatar/dock reset, and system Reduce Motion. No account network calls.
- Android `HistoryInteropTest`: runtime generation of an empty canonical iOS SQLite history archive, fabricated in-memory music, export/merge and rejection of corruption.

From `android/`, run:

```bash
./gradlew :app:testDebugUnitTest --tests "dev.magictiles.android.settings.Weekly*Test"
./gradlew :app:connectedDebugAndroidTest -Pandroid.testInstrumentationRunnerArguments.class=dev.magictiles.android.settings.WeeklyReportUiTest,dev.magictiles.android.settings.WeeklyRevealUiTest
```

With a device, test the actual Settings app entry: each appearance, tap/drag bottom handle, interrupt animation with opposite drag, try short/long swipes from the header and Android Back, reopen with Reduce Motion, rotate while a historical date is selected, and confirm the avatar moves without disappearing and the miniplayer/dock return only after closing. Verify the share preview uses a frozen frame and slides stop while backgrounded. Save PNG via Files; on API 29+ also test non-destructive Photos insertion. Android 26–28 intentionally use Files rather than requesting broad storage access. Android port uses native Compose surfaces instead of Apple’s SwiftUI Liquid Glass renderer; the exact glass shader and pixels are not an equivalence claim.

Shell comparison baseline: the native iOS 0.45.12 capture at commit `e07a2c2` and the prior Android 15 smoke (both measured in logical points). The source geometry tests lock 148×48 handle target, 45→22 plate, 148/132→74/96 widths, 64-point header, 44-point appearance slots with four-point outer padding, responsive report/mask width and the release's critical-damping frame equation. The Android instrumentation uses the actual Settings view and checks the label frames do not move as all three skins are selected. Its optional report reader supports frozen dates/art only for offline fixture creation. Apple platform fonts/compositor/sampling and UIKit's predictive gesture velocity are not declared bit-identical to Android.

Settings → Profile: the account screen is mounted at the final measured size before a circular portal starts from the actual Settings avatar. The 380 ms open and 320 ms close refer to the profile portal, not the separate Weekly recap spring. Only a single avatar is drawn during the flight; the real destination retains its 112-point size and is restored at rest. The underlying Settings scroll stays mounted, a second Back cannot leave it mid-close, and Android Reduce Motion skips the flight. The active game interface style, not the music look picker, chooses editorial versus legacy profile layout. `ProfilePortalMetricsTest` verifies anchors, endpoints and reversing at the currently drawn pose; `SettingsProfilePortalUiTest` uses production portal/identity/toolbar with fictional values, no accounts or provider requests. It does not assert pixel identity of platform fonts, the account backdrop, or the separate native avatar photo viewer.
