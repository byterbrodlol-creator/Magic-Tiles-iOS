# Spectrum Wave

Wave is a native destination between Music Library and Online. Its palette is
derived from the active recording's known mood, or the selected mood when the
recording is unlabeled. Appearance → Wave darkness changes only Wave. The
original Spectrum appearance preferences are never rewritten. The library header
and source tabs stay in place as the Wave content opens beneath them. Reduce
Motion disables the spatial transition and decorative background animations.
Any Mood blends palettes from the local taste profile; the empty print animates
without a playing track.

- Wave finds and downloads music only through the configured Telegram music bot.
  Manual imports and other music screens are unchanged. Existing library recordings
  are seeds for discovery and are not replayed as new recommendations. Search favors
  the local taste profile and excludes known recordings, recent listens and dislikes.
- Automatic Telegram search requires separate opt-in in Wave. The previous permission
  to read history is not permission to send new requests. Wave submits relevant artist
  and track names to the verified bot, and may post the selected track in that private
  bot chat. Automatic searches start only while Wave is active in the
  foreground, and do not continue after revocation.
- Telegram downloads are temporary until a listener saves a track. A download
  is revalidated against live file permissions and given a byte ceiling, even
  with unknown size. The next-three queue is a target, not a guarantee. A
  percentage is shown only when the file size is known. Search stage progress is
  separate from actual transfers.
- Telegram does not guarantee per-track mood metadata. A named mood may have
  no verifiable matches; this Telegram-only revision uses Any Mood rather
  than labeling arbitrary songs with an unverified mood.
- Swipe vertically across the time bar to switch between the flat rail and
  the audio waveform, or use the dedicated waveform button. Drag sideways to
  seek. An empty Wave opens the same panel and explains that audio samples
  will appear when a track is ready, rather than inventing a waveform.
- Likes are persisted locally. Downloadable items are imported through the
  existing library path; a playable WAV, MP3 or other supported local file is reused.
  Dislikes exclude and skip the recording; they never delete imported audio.
- On tab exit the Wave transport releases audio ownership. While playing on
  the lock screen, the normal audio background entitlement and remote
  transport are reused; no autonomous search after a user force-quit is promised.

## Checks

The IPA workflow runs the WaveRankingTests fixtures, in addition to the existing
player/catalog tests. Spectrum visual CI captures default, dark, alternate-rail,
loading, empty discovery, manual search and transition scenarios with
synthetic, network-free fixtures. Verify on a signed iPhone: a genuine
download, remote Next after lock, live Telegram opt-in/download, permissions,
a compact buffer on slow Wi-Fi, and unchanged library/online appearance
after leaving Wave.
