# Wave recommendation refinements

The candidate sources and the recommender are separate. Public catalogue
metadata supplies candidates; eligibility checks always run before taste
scoring or exploration. No listening history, local-file name, likes list, or
account identifier is sent to another recommendation service.

## Artist expansion policy

- [Last.fm artist.getSimilar](https://www.last.fm/fr/api/show/artist.getSimilar)
  accepts a public artist name or MusicBrainz ID and requires an application
  API key, not user authentication. Its
  [developer introduction](https://www.last.fm/fr/api/intro) warns against
  sustained high-volume requests and asks commercial users to contact Last.fm.
  No guaranteed numeric quota was verified. Do not send history, use third-party
  keys, or ship integration enabled without an approved application/account and
  terms review. Adopt only with explicit enablement, bounded client requests,
  caching permitted by the agreement, and backoff (honor Retry-After or API
  error 29). A similar-artist result is a search lead, not permission to play
  or download the track.
- [MusicBrainz artist search](https://musicbrainz.org/doc/MusicBrainz_API/Search/ArtistSearch)
  offers tags but no equivalent getSimilar endpoint in the documented service.
  Same-tag artists are only heuristic candidates. The public API requires a
  meaningful User-Agent and
  [one request per second](https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting)
  unless otherwise arranged. It requires separate coordination for commercial
  use. Core data are CC0; review
  [supplementary data terms](https://musicbrainz.org/doc/About/Data_License)
  before reusing genres/tags.

## On-device ranking

Represent each recording by normalized, sparse artist / genre / declared mood
features, and a time bucket only if a trustworthy release year is available.
Use timestamped positive reactions, decay them by time and compare the candidate
with the aggregate profile using cosine similarity. Missing features are not
inferred from BPM or treated as contrary evidence.

Exploration chooses among eligible familiarity groups, not between arbitrary
tracks. Thompson sampling uses local outcomes; failed network requests and
interrupted sessions are not votes. Preserve a priori hard filters (provider
access, duplicate or blocked IDs, mood) and the existing queue/art transitions.
