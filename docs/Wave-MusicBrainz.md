# MusicBrainz metadata in Wave

WaveRanking 2.0 is a separate commit. This integration does not add another
audio source or a new AI service. The existing Telegram adapter still resolves
the exact song, verifies the bot and message, checks save permission and
downloads or rejects the audio. MusicBrainz records are never placed directly
in the ready queue.

- **Discovery:** a small number of literal seed artist names are looked up via
  the public recording search. An exact artist/title match can carry the
  recording and artist MBIDs, an official release/album name, era and
  recognized genres or subgenres. The client also supports direct artist and
  release-group lookup. Ambiguous recordings or mismatched durations do not
  inherit catalogue labels. Album and artist identity aid variety; recording
  IDs supplement Telegram and normalized-title deduplication. No URL from
  MusicBrainz is used to get audio.
- **Mood:** named modes require explicit, unambiguous positive recording tags,
  never a genre, artist label, inferred sound or album title. Catalogues are
  often untagged; a named mood can have no eligible recordings. Any Mood
  still ranks Telegram suggestions when MusicBrainz has no matches or fails.
- **Transport:** direct HTTPS to `musicbrainz.org/ws/2` from the phone; no
  shared server, credentials, cookies, redirect following or API keys. Only
  literal catalogue terms are sent, never the account identifier, taste
  vector, ratings, history or playlist. The app/version/User-Agent includes
  the repository contact URL. A single actor serializes requests and waits
  at least one full second between them; overloaded responses are backed off.
  See [MusicBrainz API](https://musicbrainz.org/doc/MusicBrainz_API) and
  [rate-limiting policy](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting).
  Public API use is free for non-commercial apps; confirm terms with MusicBrainz
  before using this integration commercially.
- **Offline:** the bounded on-device cache stores only public metadata; cache
  hits are fresh for 7 days and may be reused offline or after transient
  errors for up to 60 days. When the phone is offline, already staged audio
  remains available; no new Telegram audio is possible without a network.
- **Consent and accounts:** fresh automatic Telegram setup explains both
  services. Previously enabled Telegram alone does not silently grant new
  metadata lookups: turn on MusicBrainz metadata in the existing Wave menu.
  Taste, recent history and adaptive weights have separate local namespaces
  for each app account. The pre-existing unscoped profile is preserved in
  the signed-out profile, rather than copied to an arbitrary account. Signed-in
  Wave favorites are seeded from their own saved tracks, not another account’s
  favorites. The shared library can still supply non-feedback cold-start seeds. On
  account switch Wave drops the old session and invalidates in-flight results.
  The device media library and public metadata cache are not profiles.

## Tests

Swift fixtures cover recording/artist/album response parsing, exact matching,
missing data, duplicate catalogue IDs, mood-tag conflicts, duration checks,
one-request-per-second serialization, cancellation, stale-cache reuse without
network, server backoff and separate account histories. Native playback and
live Telegram require a device check. The cloud executor received HTTP 403
from an intermediary for the live MusicBrainz smoke test, so service reachability
from a phone is unverified. The CI visual fixture uses local
synthetic audio and does not contact either service.
