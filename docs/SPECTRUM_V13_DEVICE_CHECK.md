# Spectrum Player V13 device check

V13 is ported to the existing native player; the HTML is not bundled. The library
adds **Downloads** beside **All**. The tab opens existing online sources, displays
one active transfer, and supports cancellation and retry. Closing the library
cancels an unfinished transfer; switching library tabs does not. Once the file
is being imported, the library transaction finishes to avoid duplicate retries.

## Check with the unsigned CI build on an iPhone

- Enter from the game’s Spectrum page: hold RHYTHM for a full fill, release early,
  drag away, open again after returning, and try while gameplay or loading blocks it.
- Play, pause, and switch covers rapidly. Compare Vinyl with standard Spectrum,
  including a long RU/EN title, two-track and long queues, and 60/120 Hz motion.
- Open Library → Downloads, search Archive or Audius, import a permitted recording,
  switch tabs mid-download, cancel, retry, and verify the resulting local track.
  Test interruption with no Wi-Fi and verify no duplicate imported track.
- Exercise queue Add, Play Next, Shuffle and grip-only reordering. Verify the active
  track stays put and changing filters does not cancel the download.
- Exercise seek rail/waveform and full lyrics on tracks with and without timing.
  Check manual lyric scrolling, VoiceOver and Reduce Motion, and narrow Safe Areas.

Native CI validates compilation and unit tests only. Keep V13 out of a production release
until the above V13 UI and playback checks pass on a physical iPhone.
