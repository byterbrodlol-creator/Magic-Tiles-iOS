# Wave personalization

This supersedes the cache-only ranking notes for Wave. The original deduplication, cooldown, duration, consent, artist repetition and Telegram request limits remain admission gates. The ranker plans up to 28 candidates. Only three may be prepared. Wave never downloads a track just to compare it with another.

## Discovery

In Any Mood, enable automatic Telegram search and MusicBrainz, then enable similar artists via ListenBrainz separately. The new toggle is off by default. After a strong positive outcome Wave can use a verified artist MBID. Without an ID it rotates recent positive names through the existing optional artist lookup slot, accepting only one exact normalized match. The radio request sends one artist MBID to api.listenbrainz.org, no account, token or listening log. Public neighbor names can become search terms. The radio client uses medium mode, a three-second request timeout, a bounded ephemeral cache and response limit. Shared neighbors are favored. Empty responses fall back to the existing catalog. Only artist names are taken from the response. Recording titles and playable audio still require the regular providers.

Source labels describe which route supplied a suggestion, not audio ownership. A track tagged MusicBrainz can also have appeared in Telegram. Within the selected exploration arm, source sampling considers up to five nearby alternatives. Manually picked plays are excluded from this source estimate. No new training backend or model weights are required.

## Local decisions

* The profile-specific radio ledger keeps 256 outcomes, 96 feedback directives and per-source counters. The existing long-term taste, saved items, explicit reactions and block list remain shared across modes. Session and game-specific history refine that baseline.
* The game switch prioritizes artists from played tracks. Guests can use existing local play counters. Signed-in accounts use up to 64 recent game IDs recorded since this change, intersected with their own Wave saves. No chart generation changes.
* The ranking adjustment is bounded between -0.45 and +0.32. Signals include up to eight metadata clusters, five nearest prior session prefixes, time of day, recent trends, source outcomes, overlap of artist neighborhoods, temporary fatigue and direct controls. Missing metadata stays unknown. Artist and genre directives last 30 days. Artist rest lasts seven days. Not now only suppresses related tags this session.
* Two negative outcomes reduce exploration, three suppress the active-cluster and session-neighbor bonuses, four favor familiar artists, five discard stale unprepared candidates when a buffer remains. Two recent successful discoveries increase exploration within the existing ceiling. Cooldowns, saves, blocks and library exclusions also apply to rediscovery after 30 days.
* A utility task samples 18 short windows of a verified staged file, first channel only. Spectral estimates include MFCCs, chroma, a conservative major/minor triad estimate, brightness, bass, spectral contrast, relative dynamics, silence fraction and energy contour. Cached Phonon supplies tempo, rhythm variation, attacks, sections and stems when available. These are approximate features. Sparse probes cannot prove a song is uncut or identify every key change. Bitrate is only a weak ordering hint.
* Why this track shows the strongest positive adjustment at selection time, or a generic catalog explanation. It is not a full causal attribution. Temporary feedback does not block a track. Never play delegates to the existing dislike action.

## Verification

The read-only Wave checks workflow runs standalone fixtures, both localization catalogs and iOS type checking with DEBUG. Wave Debug shows offered, attempted and ready counters plus outcomes from the bounded ledger. A chronological replay predicts the next artist using only earlier events. Its denominator excludes cases with no predictions. Simulated skips rerank a copy of the current pool. These diagnostics do not measure user satisfaction on unheard alternatives.

Before release, check a physical device with Telegram enabled, disabled and throttled, change accounts during a download, revoke radio access, switch moods, seek, skip and resume from the lock screen. Measure time to first audio, CPU and energy during the probes, artist variety, qualified listens and successful downloads per source. Compare against the parent branch on the same catalog.
