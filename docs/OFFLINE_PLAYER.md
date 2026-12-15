# Spectrum offline music mode

Native offline player; standard edition only.

- Long-press the Spectrum RHYTHM title; the title fills with the current accent. The music mode is independent of chart generation and shares saved songs, playlists, favorites and the existing theme system.
- Playback has its own lifecycle, queue and isolated progress publisher. Audio preparation is off-main; waveform extraction reuses the studio's cached audio overview. Only the current request may publish results.
- Swiping the seek bar upward reveals bottom-aligned waveform bars instead of the rail and thumb; horizontal drag still seeks. No waveform hint or lyric overlay. The lyrics card uses the existing LRC parser and supports full screen.
- Media library opens from the measured button frame with a 380 ms mask and returns over 240 ms. The player and library are isolated by explicit z-order. There is only one navigation back button. Track rows reuse SpectrumLibraryScrollMotion and native drag/drop.
- Queue and library have drag reordering; library order is a separate listening preference, not gameplay statistics. Existing playlists are read from the shared catalogue.
- Repeat, shuffle, separate skip glyph animations, heart particles, shared theme selection, sleep timer, Reduce Motion and bilingual strings are included.
- This is an initial native implementation. It deliberately pauses on leaving the player or when the app is inactive to avoid competing with gameplay. Background/lock-screen playback, crossfade, true continuous adaptive theme transition and device-level motion verification remain follow-up work. The native iOS build is not validated yet. Do not treat this branch as a release.
- Portable queue regression test: swiftc Native/OfflineQueue.swift Tests/OfflineQueueTests.swift -o /tmp/offline-queue-tests && /tmp/offline-queue-tests

## System playback

- Background audio is declared in both IPA packaging recipes; the music mode continues when locked, with its UI clock suspended while inactive. Leaving the music mode stops audio, removes remote command targets and releases its audio session. Interruptions and headphone disconnection still pause playback.
- MediaPlayer publishes actual title, artist, duration, rate, elapsed time and a static image (up to 1600 px). iOS controls the expanded Lock Screen artwork presentation. This is not a custom lock screen or an animated artwork implementation.
- Background playback, lock screen and remote controls require real-device verification.

## Distribution

One unsigned standard IPA per release, retaining `com.byterbrod.magictiles`. The experimental second edition and its web/OAuth integration have been removed from future builds. Historical releases remain unchanged.

## Vinyl V8 alternate appearance

- Player settings offer a persistent Vinyl player style and independent Vinyl animations switch. The original style remains the default. The vinyl layout retains a minimal back control, top track position strip, lower settings, real codec badge (file extension), crossfading library/queue thumbnails and the existing collapsible seek rail with thumb.
- The current cover is centered when paused; the disc slides out when playback is requested and remains open across asynchronous track changes. The previous adaptive accent is retained until the next palette resolves. The disc label rotates with a compositor animation suspended when the player is obscured or inactive. Reduced Motion is respected.
- Library selection does not dismiss the list; current thumbnails show the disc and queue has a separate shuffle action. Existing library scroll motion, playlist filters, drag/drop, playback, lyrics and sleep timer are retained. The vinyl library uses a slide/fade transition instead of clipping. The native implementation needs iOS compilation and device motion verification; it is not the HTML prototype.

## Native visual correction after device recordings

- Vinyl uses the full-width artwork stage, a single centered cover at rest, no side previews, straight controls, neutral background, compact top indicator and a fixed player/control region on normal-height devices. Smaller screens can scroll all content.
- Custom path-based glyphs replace system symbols in music mode; the settings sheet uses the existing theme/sleep values and independent motion switch. No system menu for player settings.
- No screen-wide accent animation or library portal clipping. Thumbnail transitions use opacity/scale without masks; active thumbnails reserve space for the disc. Queue swipe no longer competes with row drag or list scroll; adding tracks returns to queue.
- Disc rotation uses a small Core Animation layer, with phase-preserving acceleration and braking; cover and grooves remain static. Lyrics only invalidate when their real active line changes. Waveform peaks are reduced once per samples change; actual audio seeking happens on gesture end instead of publishing system metadata on every pointer event. Shuffle consumes the advertised next item.
- iOS compilation and device performance verification are required. No claim of measured FPS or exact pixel parity.

## Device feedback: layout and interaction stability

- Track titles use a fixed-height, single-line viewport and compositor-driven back-and-forth marquee only when needed. Reduce Motion uses truncation. No track title can resize the control region.
- Both appearances place settings at the right of the library/queue action row with an explicit 48 x 52 point touch target. The intentional collapse of the seek region may still move the row vertically.
- Vinyl's track strip renders the actual catalogue count in one Canvas and displays the exact current index/total. No artificial cap at 12. The indicator follows the real preview while dragging.
- Reuse the game's angular Spectrum glyphs for navigation and favorites; player-specific transport glyphs are enlarged to a consistent design grid. Keep the approved Vinyl play-button style.
- RHYTHM holds complete the accent fill before presentation; premature releases cancel and reset. Opening is guarded against duplicates and reset on dismissal. Existing restrictions during chart loading, gameplay and multiplayer remain.
- Library uses an opaque slide, not a transparent full-screen crossfade. When waveform samples are unavailable, show the seek rail inside the allocated region rather than a blank display. Neighbor artwork is hidden at rest in Vinyl. Device verification still required.
