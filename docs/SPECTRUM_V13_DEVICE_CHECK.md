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

## Visual regression pass

The two supplied iPhone recordings were reviewed before the update. Around
10.25 s in the first recording, the earlier white cover briefly shares the new
title. Around 7.5–8.75 s in the second, the cover/title/accent are out of phase
and the waveform flashes or falls back to a rail. These are baseline examples,
not recordings of the corrected build.

The **Spectrum player visual capture** workflow builds the actual native
player in a separate simulator fixture with generated WAVs and covers. It
uploads paused Vinyl and Spectrum, rail, queue, and motion captures. The
motion fixture drives the same view state and real transport with a script;
it does not simulate physical swipes. It never modifies or publishes the
standard IPA. Inspect the captured artifacts against V13 before reporting
visual results. On a physical phone still check cancellation, hit areas,
rapid swipes and taps, pause/resume with LRC, Audio Session, Adaptive during a
fast song change, and frame pacing with long playlists.
