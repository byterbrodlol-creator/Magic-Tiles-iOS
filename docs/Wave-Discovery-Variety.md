# Wave recommendation variety and mood availability

The queue exposed two independent gaps: one known artist could consume every search slot, and named moods depended on exact MusicBrainz recording tags and its availability.

- Discovery keeps at most two of its three artist search slots for known favorites, and fills the remainder with new artists. With Ricky Montgomery as the sole anchor, the initial queries also include Cavetown and mxmtoon. A small editorial neighbor map and optional MusicBrainz artists with an exact previously known genre tag seed discovery; if there is no evidence about similar artists, the starter list is exploration, not claimed similarity. Suggested artists do not become personal preferences just because they were queried.
- Admission, not just scoring, prevents repeated artists in the upcoming queue and immediate repeats against the current/last song. A sparse source can leave fewer than three tracks rather than fill with duplicates.
- The four named moods blend exact MusicBrainz recordings with a small rotating list of individually curated recordings. This supports named modes even when MusicBrainz is disabled, unresponsive or has no matching tags. Candidate scoring still uses the local profile and mood. No playlist includes audio; every chosen recording must resolve by title and artist to permitted Telegram audio and pass existing download and eligibility checks. A mode change fills the next queue without cutting off the current song.
- The optional genre query uses the same direct, cached, rate-limited [MusicBrainz artist search](https://musicbrainz.org/doc/MusicBrainz_API/Search/ArtistSearch). Telegram opt-in, network conditions, request and download ceilings and protection checks are unchanged.

Live bot availability, match coverage and named mood playback still need iPhone validation.
