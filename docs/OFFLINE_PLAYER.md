# Spectrum offline music mode

Development branch only. No version bump, release, IPA or workflow dispatch.

- Long-press the Spectrum RHYTHM title; the title fills with the current accent. The music mode is independent of chart generation and shares saved songs, playlists, favorites and the existing theme system.
- Playback has its own lifecycle, queue and isolated progress publisher. Audio preparation is off-main; waveform extraction reuses the studio's cached audio overview. Only the current request may publish results.
- Swiping the seek bar upward reveals bottom-aligned waveform bars instead of the rail and thumb; horizontal drag still seeks. No waveform hint or lyric overlay. The lyrics card uses the existing LRC parser and supports full screen.
- Media library opens from the measured button frame with a 380 ms mask and returns over 240 ms. The player and library are isolated by explicit z-order. There is only one navigation back button. Track rows reuse SpectrumLibraryScrollMotion and native drag/drop.
- Queue and library have drag reordering; library order is a separate listening preference, not gameplay statistics. Existing playlists are read from the shared catalogue.
- Repeat, shuffle, separate skip glyph animations, heart particles, shared theme selection, sleep timer, Reduce Motion and bilingual strings are included.
- This is an initial native implementation. It deliberately pauses on leaving the player or when the app is inactive to avoid competing with gameplay. Background/lock-screen playback, crossfade, true continuous adaptive theme transition and device-level motion verification remain follow-up work. The native iOS build is not validated yet. Do not treat this branch as a release.
- Portable queue regression test: swiftc Native/OfflineQueue.swift Tests/OfflineQueueTests.swift -o /tmp/offline-queue-tests && /tmp/offline-queue-tests

## System playback and external library

- Background audio is declared in both IPA packaging recipes; the music mode continues when locked, with its UI clock suspended while inactive. Leaving the music mode stops audio, removes remote command targets and releases its audio session. Interruptions and headphone disconnection still pause playback.
- MediaPlayer publishes actual title, artist, duration, rate, elapsed time and a static image (up to 1600 px). iOS controls the expanded Lock Screen artwork presentation. This is not a custom lock screen or an animated artwork implementation.
- Spotify entry is in the music library header, not gameplay. The default build opens the official Spotify library externally. A read-only adapter for saved songs and playlist listings is included but intentionally disabled: Spotify Developer Policy prohibits game integrations, even without audio downloads. Only after explicit authorization from Spotify and provisioning a registered client ID may a compliant build set SpotifyLibraryApproved and SpotifyClientID in its Info.plist. Register the exact redirect com.byterbrod.magictiles.spotify://callback. The OAuth flow uses ASWebAuthenticationSession, PKCE and state checking. No client secret, passwords, audio retrieval or gameplay integration; tokens remain in memory and are discarded on closing the sheet. No Spotify account or server configuration has been tested.
- Background playback, lock screen, remote controls and Spotify UI still require native device/build testing. No IPA was built for this commit.

## Two editions

One source tree, two unsigned IPAs per release: Magic-Tiles-VERSION.ipa and Magic-Tiles-Spotify-VERSION.ipa. Standard keeps com.byterbrod.magictiles. Spotify uses com.byterbrod.magictiles.spotifyedition and separate app storage (local songs and settings are not automatically shared). SPOTIFY_EDITION compiles out the Spotify integration and button from Standard. Both pipelines reuse the already built C++ and model artifacts, then compile Swift a second time and check both archives. GitHub publishes both assets under one immutable tag only after successful checks.

Spotify Edition currently exposes an experimental embedded official web player (WKWebView); it does not require the Spotify app to open the website. Actual full-song streaming, Premium login, DRM support and background playback in WKWebView are unverified and may fail. This is not the Web Playback SDK or a native Spotify streaming client. The read-only OAuth integration stays disabled pending authorization and client configuration; no DRM bypass, media extraction or unauthorized API activation is included. Spotify policy applies to unofficial distribution too. Native build and real-device validation are pending; no workflow dispatch or IPA release was made for this change.

## Vinyl V8 alternate appearance

- Player settings offer a persistent Vinyl player style and independent Vinyl animations switch. The original style remains the default. The vinyl layout retains a minimal back control, top track position strip, lower settings, real codec badge (file extension), crossfading library/queue thumbnails and the existing collapsible seek rail with thumb.
- The current cover is centered when paused; the disc slides out when playback is requested and remains open across asynchronous track changes. The previous adaptive accent is retained until the next palette resolves. Only the disc label has a local animation timeline, suspended when inactive. Reduced Motion is respected.
- Library selection does not dismiss the list; current thumbnails show the disc and queue has a separate shuffle action. Existing library scroll motion, playlist filters, drag/drop, playback, lyrics and sleep timer are retained. The vinyl library uses a slide/fade transition instead of clipping. The native implementation needs iOS compilation and device motion verification; it is not the HTML prototype.
