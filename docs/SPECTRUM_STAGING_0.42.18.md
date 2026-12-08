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
- Social visitor opening currently retains native sheet; source-avatar shared-element transition and exact social mockup layout remain to be implemented/verified.
- Vion and theme forms are initial styling passes, not complete pixel-identical rebuilds. Avatar crop layout remains existing native implementation.
- Complete remaining playlists, analysis, settings and account screens before final IPA.
