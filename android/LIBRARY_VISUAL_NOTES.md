# Music library reference checks

Reference: iOS 0.45.12, immutable commit `e07a2c285e63`. Native measurements
were taken from the matching 1206 × 2622, 3× captures, not made by rescaling
the Android 1080-wide smoke screenshots. Source references:
`OfflinePlayerLibrary.swift`, `MusicAppearance.swift`,
`LibrarySongRows.swift`, `PlayerArtistScreen.swift`, and `SpectrumVisuals.swift`.

| iOS fixture | Reference measurement implemented |
| --- | --- |
| Spectrum library | 55 pt header, 16 pt insets; source strip y 351–483 px, plate 32 pt; search y 537–675 (46 pt), filters y 711–843 (44 pt); 68 pt rows, 43 pt square artwork with 3 pt surrounding space. Vinyl paper RGB `#141519`, filter surface `#1B1D21`. |
| iOS 18 / iOS 26 library | Black browser, separate 44 pt toolbar and 62 pt title area, 20 pt category insets, 49 pt cells, 42 pt inset rules; adaptive 135–260 pt covers, horizontal/vertical grid spacing 16/20 pt; corner radii 7/13 pt. |
| iOS 26 artist | Full-width portrait; 402 × 0.86 = 345.72 pt hero, 44 pt circular back at 12 pt inset, 50 pt Apple play action, persistent local follow state, 46 pt local artwork and wrapped track titles. |
| Spectrum album without catalogue results | 68 pt square art and title, 14 pt block spacing, persistent 52 pt GET ALL with a 0.26 × height slant; permission text retained. Canonical verification and Telegram approval remain separate, explicit actions. |

The geometry tests check the source marker endpoints, grid and native aperture;
the Compose fixture checks control height, selection and the empty catalogue
action without contacting a provider. The 380 ms source opening uses the
reference Bézier; the selector and reversed aperture both return in 180 ms.
The closing Wave layer is noninteractive and its work and temporary playback
are cancelled at source exit, independently of its retained visual lifetime. The
indeterminate transfer rail is 4 pt high, a 40%-wide diagonal band on a 1.72 s
clock; measured transfer progress uses the pinned 280 ms curve.

A same-state Android screenshot and motion pass is still required. Android fonts
and status/navigation areas are not the licensed iOS text/system surfaces; the
platform dock/glass is outside this patch. SF symbols are represented by app
geometry or Android vectors. The compact visible SAF action on an empty library
is Android-specific; once populated, Spectrum exposes it in the source menu and
Apple exposes it on Songs. Artist catalogue opt-in/confirmation, dismissal
during transfer, adaptive palette delivery from the host, complete Wave poster pixels,
and native sheet navigation are not asserted pixel- or frame-identical.
