# Spectrum offline music mode

The standard edition shares its library and transport with [Cloud Music](CloudMusic.md).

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
- MediaPlayer publishes title, artist, album, duration, rate, elapsed time and a static image up to 1600 px. On iOS 26 and later, it can also request animated covers. iOS controls the expanded Lock Screen presentation.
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

## Shuffle and Wave

Tap the same shuffle button to move from off to regular shuffle, then Smart Shuffle, then off. Sparkles identify Smart Shuffle. A Wave badge marks each pick in the library, queue and both player sizes. The queue inserts one eligible pick after two or three songs. If there are no unique candidates it continues with the remaining songs.

## Lock Screen artwork

On iOS 26 and later turn on **Settings → Lock Screen → Full-screen artwork → Animate artwork**. The app preserves saved preferences and defaults animation to off when no preference exists. Favorite remains independent. Older versions use the still cover.

- **Choose cover from Photos** in Edit song accepts an image or a 1:1 or 3:4 movie up to 30 seconds, 60 fps, 4096 pixels per side and 24 MiB. Use footage you have permission to use. Saving keeps a local silent copy and a still from the first frame. Restore embedded cover removes both custom files. A custom still takes precedence over online matches. Custom movies stay on that device.
- When motion is enabled and no custom art is set, Spectrum searches Internet Archive by artist and album on unmetered connections. It verifies the song title locally. It skips missing metadata, ambiguous releases, different editions, restricted files and unrelated videos. Eligible covers are original public-domain or CC0 files with an explicit cover name such as cover.1x1.mp4 or artwork.3x4.mov. Availability is limited. The still cover remains when no movie qualifies.
- The player uses [MediaPlayer animated artwork](https://developer.apple.com/documentation/mediaplayer/providing-animated-artwork-for-media-items) with local files, matching previews and the aspect ratios supported by the device. It avoids movie downloads during Low Power Mode. System accessibility and battery settings can suppress motion. Background downloads are cancelled when the current request changes. The device may evict the 96 MiB cache. Negative searches expire after a day.
- The [reference project](https://github.com/m8tec/apple-music-animated-artworks) uses Apple website credentials for a catalog extension. The [Apple Developer Program License Agreement](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) governs retrieval and caching of Apple materials. This build uses no website credentials, private Apple APIs or Apple Music motion downloads.
