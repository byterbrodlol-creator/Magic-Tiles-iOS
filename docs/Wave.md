# Spectrum Wave

Wave is a native destination between Music Library and Online. Its palette is
derived from the active recording's known mood, or the selected mood when the
recording is unlabeled. Appearance → Wave darkness changes only Wave. The
original Spectrum appearance preferences are never rewritten. The library header
and source tabs stay in place as the Wave content opens beneath them. Reduce
Motion disables the spatial transition and decorative background animations.
Any Mood blends palettes from the local taste profile; the empty print animates
without a playing track.

- Discovery fetches public Audius metadata and ranks it locally against known
  recordings, recent listens and user feedback. Internet Archive is not a Wave
  source; its manual import remains available in Online. Mood modes reject
  unclassified results rather than silently relaxing the filter. The empty
  screen offers a manual retry on another result page. Its progress counts
  completed searches and ranking, separately from any byte transfer.
- Telegram is optional and disabled by default. Wave restores a saved session
  and reads at most four pages of 32 messages from the verified music bot chat,
  with a short time budget. It matches metadata on-device without sending bot
  commands or querying other chats. It rechecks file permissions immediately
  before downloading and enforces a byte limit even when file size is unknown.
- The next-three queue is a target, not a guarantee: a track must be playable,
  new to Wave, not blocked and in the selected mood. Streamed sources prepare
  a playable asset; Telegram uses temporary downloaded files without re-encoding
  and stops preparing bulk files on restricted or expensive network paths. The
  ready count excludes the current song, and a transfer percentage is shown
  only when the source reports a byte total; preparation without a measurable
  total is indeterminate.
- Swipe vertically across the time bar to switch between the flat rail and
  the audio waveform, or use the dedicated waveform button. Drag sideways to
  seek. An empty Wave opens the same panel and explains that audio samples
  will appear when a track is ready, rather than inventing a waveform.
- Likes are persisted locally. Downloadable items are imported through the
  existing library path; a provider's stream URL is not used as a download URL.
  Dislikes exclude and skip the recording; they never delete imported audio.
- On tab exit the Wave transport releases audio ownership. While playing on
  the lock screen, the normal audio background entitlement and remote
  transport are reused; no autonomous search after a user force-quit is promised.

## Checks

The IPA workflow runs the WaveRankingTests fixtures, in addition to the existing
player/catalog tests. Spectrum visual CI captures default, dark, alternate-rail,
loading, empty discovery, manual search and transition scenarios with
synthetic, network-free fixtures. Verify on a signed iPhone: a genuine
stream, remote Next after lock, live Telegram opt-in/download, permissions,
a compact buffer on slow Wi-Fi, and unchanged library/online appearance
after leaving Wave.
