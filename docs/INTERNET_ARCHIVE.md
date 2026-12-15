# Internet Archive in Spectrum Vinyl

The user-provided [MusicConnect-Archive reference](https://github.com/DancingMusic/MusicConnect-Archive/blob/25600db/src/index.ts) was inspected with its tests. We use the public endpoints without incorporating its TypeScript. Search results are releases, not artificial tracks: expand a release to list individual recordings. Original/derivative links deduplicate alternate versions of the same file within one release. Searching title, creator, album and descriptive fields uses Archive's item index; a track in an album not indexed under its name can be found by opening the album, not by guaranteeing track-level global search.

- InternetArchiveCatalog: public release search, paged results, per-item metadata, supported audio formats, private/restricted flags, explicit Creative Commons rights, bounded metadata cache.
- InternetArchiveTransfer: cancellable HTTPS transfer with progress, byte cap, media validation and no partial-file retention. Import uses Magic Tiles' duration and fingerprint path, adding source and license credit. Metadata access does not prove file access. Unrecognized or missing rights do not unlock playback; recognized NC/ND recordings are listening-only, not gameplay imports.
- InternetArchivePlayback: AVPlayer transport uses the existing Spectrum Vinyl player, audio session, seek, clock and lyrics. No Spotify, site or WebView. A remote recording is not entered in the local gameplay queue by starting its stream.
- InternetArchiveLyrics: exact normalized title/artist, original version labels retained, duration tolerance of two seconds and an album tie-breaker. Missing or ambiguous matches are not displayed. Embedded audio lyrics take precedence for imported files.

## Live probes and device acceptance

Before implementation, Advanced Search returned two distinct ambient pages (176 results in the sampled scope), public metadata covered multi-file items, and MP3/FLAC byte ranges returned 206 with expected file signatures. JPEG covers returned 200. Explicitly CC BY samples included InRomania and ESCALE_Reposition; item discovery also produced recordings without rights metadata or with NC/ND restrictions. The narrow commercial song query returned no result and should not be treated as a mainstream distribution catalogue.

On an iPhone, verify at least: start/seek/pause in Vinyl, malformed or missing media, cancellations and retried downloads, importing a permitted MP3 and FLAC, metadata/credits after restart, successful chart generation separately in Adaptive and Phonon, and that mismatched or absent LRC is not rendered. CI does not establish physical playback or UI performance.
