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
