# Spectrum redesign staging — based on 0.42.18
Base: 8be0683977de784e95fc8035064047db36beab55. The old accumulation branch is retained for comparison. No release version or workflow change, no IPA build. This branch is a staging checkpoint, not a tested release.

## Implementation
- Preserve Motion 2.0 and vector icons from main; transfer approved match and multiplayer changes using the original commit's contextual hunks, reconcile track row icon change.
- Optional three-second rests before crowns and endless; medal counts and menu exit. Existing gameplay board, tile rules, scoring and engines untouched except optional rest control.
- Full-screen song statistics and nested session history/results use a 580ms Spectrum Sweep (three accent shades plus actual view). Long press uses existing 2.55s gesture. Metadata split is explicit and reviewable.
- Spectrum styling for profile editor, single photo picker, social tabs/cards, Vion toolbar and theme forms; retain current settings/data schema. Existing public profile uses saved appearance after its normal fetch. No extra server calls in list rows.
- Preserve lyrics/cover tools, current charts and exports, all social actions.
## Remaining visual acceptance
- Verify iOS compilation and physical-device behavior before merge. Native iOS build intentionally not run.
- Social visitor opening now uses measured source and destination frames, ProfilePortalMask and SpectrumFlight, with the original native sheet retained for Legacy. Verify interactive behavior and remote appearance arrival on device.
- Theme studio uses custom Spectrum layout and every existing color group. Vion transport, tool panel and real export state styled; avatar crop geometry/gestures unchanged with new surface and buttons. Exact visual parity and a timed-lyric preview in Vion remain unverified/not implemented. No new appearance/server settings.
- Complete remaining playlists, analysis, settings and account screens before final IPA.

## Playlist, Analysis and Settings follow-up
- Spectrum playlist management and add-to-playlist screens reuse persisted fingerprints. Two songs use diagonal covers plus theme accent cells; 0–4 have dedicated layouts, larger playlists render all existing covers into a 384px local cached mosaic. No server/schema changes. At very high counts the finite-resolution cells become too small to distinguish.
- Chart analysis uses actual ChartReport fields, one difficulty at a time, density comparison, pattern diagrams, lane distribution and original validation details.
- Settings retain all original bindings and available engine choices. Stable selection cards spring and sweep their labels; short highlight runs only on selection. Hit color has a custom expandable selector with actual color swatches, including Judgment. No demo test tile is added.
- Audio timing retains real metronome/offset logic. Account screens remain pending; no IPA/CI run requested. Native device validation and compile remain pending.

## Account and recovery codes follow-up
- Compact Spectrum sign-in, registration and recovery fields, no decorative account banners. Existing login and private profile routes retained. Account settings and password/recovery/delete actions use Spectrum transitions, actual AccountStore calls, and existing destructive confirmation.
- Automatically presents a non-interactively-dismissible recovery screen when server-issued codes arrive (registration or replacement), even in public profile preview. Uses actual code count, no mock codes. TXT, paginated PDF and PNG generated in memory; system Files export, local-only expiring clipboard; explicit acknowledgement required before clearing codes. No new server requests or persistent secret caches. Exported files contain unencrypted credentials and must be kept private. Legacy remains available with its original inline code display.
- All eleven design groups implemented or staged; native compilation, device validation and earlier documented Vion live-preview gap remain pending. No IPA build requested.

## Public profile — Editorial (approved concept 02)
- Open own and visitor profiles use left-aligned identity, circular avatar on the right, a thin divider, angular neutral XP panel and unified light vertical statistics with dark ink. Existing real statistics, avatar destination measurements, avatar viewer, personalized backdrop/particles and shared arrival/glyph/date/number animations retained. Owner-only controls stay private and visitor social actions remain. Legacy layout retained. Native compilation and on-device acceptance pending; no build requested.
