# Spectrum Vinyl — native acceptance

Design source: the supplied Spectrum Vinyl V9 interactive reference. Real catalogue, audio, LRC, settings, app typography, appearance tokens and playback services remain the source of truth. This implementation preserves the integrated native Telegram preview from PR #15; it does not add Spotify or a WebView.

| Scenario | Native implementation | Device acceptance |
|---|---|---|
| Entry / exit | RHYTHM holds 650 ms plus one display frame, cancels on release/travel/disable/background; fixed 44 pt minimum row. | Hold at either edge, release mid-fill, cancel by moving, return and re-open; confirm gameplay and multiplayer never open it. |
| Cover / vinyl | 1.04W cover travel, 620 ms split, native Core Animation rotor (1.8 s/turn); retain artwork intent through loading. Stable accent and cached cover URLs. | Compare play/pause, fast left/right swipes, same-codec swaps, no duplicate cover, interrupted reveals and backgrounding. |
| Metadata / seek | Fixed title viewport with native 30 pt/s overflow animation, live queue-order strip and count; one 70 pt seek slot with rail when real peaks are unavailable. | Play a long title; collapse/expand, cancel a seek, seek horizontally; labels and hit areas stay fixed. |
| Library / queue | Actual playlist/favourites/FLAC filters; pick without dismissing, explicit enqueue/next, stable IDs and grip-only reorder. Telegram launch retained. | Check reorder vs. vertical scroll, 64+ tracks, duplicates, empty queue, add-only return, import and download. |
| Lyrics / settings | One native panel, shared mini transport, actual LRC or unsynced/plain/empty content; saved appearance and independent vinyl motion. | Compare all panels, long localized labels, scroll/active line, sleep timer, Reduce Motion, VoiceOver and iPad safe areas. |
| Release guards | Existing native compile, localization, queue, Telegram, Phonon and Worker checks; one versioned unsigned IPA. | Validate TDLib login/OTP/2FA, explicit subscription, search and imported playback with a real Telegram account; measure FPS, memory, and energy on iPhone. |

Native footage comparison, physical-device gesture/latency checks and account flows are not established by a CI result. Native screen-reader behavior, iPhone layout, and fine-grained animation parity require the playback and gesture passes in this table.

Reference browser smoke test exercised all four panels, settings-slot position with the long-title fixture, 16/64 counts, playing vinyl, and short/complete RHYTHM holds. It tests the HTML, not native visual parity.
