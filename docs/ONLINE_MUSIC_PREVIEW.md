# Spectrum Vinyl: music sources

One native player and library, built on PR #18 and preserving the ancestry of PRs #15 and #19. The local/online toggle uses a single query field. Remote searches run only after an explicit submit; the optional Telegram screen receives that text as an editable prefill, not as a bot message.

| Source | Supported behavior | Verification / constraints |
|---|---|---|
| Local | Original playback, library filters, queue, playlists, cover/lyrics metadata | Existing code and fixtures, including independent queue tests. |
| Audius | Native catalogue and streaming previews; import via provider's download endpoint only for explicit un-gated download permission, after user confirmation. Add to queue or play next after successful local import. | Public search returned 200; two independent stream samples and one explicitly downloadable track returned 206 audio/mpeg for byte ranges. Actual AVPlayer and full download play-through need an iPhone. |
| JioSaavn | Metadata only, via the existing unofficial PR #19 adapter, no audio downloads or decryption. Offers the public site when unavailable. | Metadata endpoint returned HTTP 503 from the verifier; public site returned a network access restriction in this environment. Runtime clearly reports provider failure independently of Audius. |
| YouTube Music / SoundCloud | Explicit provider search links; no native stream extraction or audio import. | Both public search URLs returned 200 HTML. Opening the target is distinct from authenticating or playing content. |
| Telegram / DeezLoad | Optional connection and approved prior native login, membership checks, bot search and guarded audio imports. | No live account was used. Device login, bot availability and protected-content handling require a real iPhone/account. |

Downloaded audio is accepted only through the supported importer with file-type, size, duration, cancellation and fingerprint checks. Streams are not saved to the library. Remote previews stop before opening Telegram, leaving the online tab, or backgrounding. Playback of stored files still uses the original local audio engine. No Spotify or new server features.
