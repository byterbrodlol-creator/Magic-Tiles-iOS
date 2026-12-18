# Spectrum Wave

Wave is a native destination between Music Library and Online. Its palette is
derived from the active recording's known mood, or the selected mood when the
recording is unlabeled. Appearance → Wave darkness changes only Wave. The
original Spectrum appearance preferences are never rewritten.

- Discovery fetches public Audius/Internet Archive metadata and ranks locally
  against known recordings, recent listens and user feedback. Mood modes reject
  unclassified results rather than silently relaxing the filter.
- Telegram is optional and disabled by default. It reads a bounded history of
  the existing verified music bot chat and matches metadata on-device. It does
  not send bot commands, retain other chats, or retrieve new bot replies. A
  file is revalidated against live message permissions before download.
- The next-three queue is a target, not a guarantee: a track must be playable,
  new to Wave, not blocked and in the selected mood. Streamed sources prepare
  a playable asset; Telegram uses temporary downloaded files without re-encoding
  and stops preparing bulk files on restricted or expensive network paths.
- Likes are persisted locally. Downloadable items are imported through the
  existing library path; a provider's stream URL is not used as a download URL.
  Dislikes exclude and skip the recording; they never delete imported audio.
- On tab exit the Wave transport releases audio ownership. While playing on
  the lock screen, the normal audio background entitlement and remote
  transport are reused; no autonomous search after a user force-quit is promised.

## Checks

The IPA workflow runs the WaveRankingTests fixtures, in addition to the existing
player/catalog tests. Spectrum visual CI captures `wave-energy` and `wave-dark`
with a synthetic, network-free fixture. Verify on a signed iPhone: a genuine
stream, remote Next after lock, live Telegram opt-in/download, permissions,
a compact buffer on slow Wi-Fi, and unchanged library/online appearance
after leaving Wave.
