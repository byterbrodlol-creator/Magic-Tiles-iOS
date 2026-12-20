# Apple player: interaction acceptance

Scope: Apple Music Classic and Apple Music Liquid Glass in the offline player. Classic uses solid/grouped surfaces and standard materials; on supported iOS versions Liquid Glass belongs on the navigation and control layer, not on every settings row. The goal is familiar behavior, not a claim that Apple Music's private implementation or animation constants were reproduced.

## Device checks

Run the same sequence on the previous and candidate build with the same song, queue and lyrics. Test both themes on iOS 26, and Classic on an older supported OS. Use a phone with a sensor housing/home indicator. Repeat the relevant checks in landscape, with larger text, and with Reduce Motion enabled.

| Interaction | Pass condition |
| --- | --- |
| Tap the grabber, then repeat with a downward drag | Return to the tab that opened the player. A short/cancelled drag returns to the expanded state; no stuck half-open sheet and no accidental track change. |
| Drag the cover or scroll a lyric / queue row | Cover tracks the drag; scrolling within Queue/Lyrics never dismisses the player. Neither the status region nor the home region masks a control. |
| Open Library search, then switch to Settings and scroll to the final row | Search is fully tappable. Navigation does not clip the button. The final row can scroll clear of the mini-player/dock, including with larger text. |
| On iOS 26, drag the selected Liquid Glass tab lens across the dock | The lens follows the finger without switching content in transit. One selection commits on release. Dragging across Player does not act like holding it; a stationary hold still returns to the game. A cancelled drag does not change tabs. Classic and Spectrum do not gain this gesture. |
| In both Lyrics and Queue, tap the small cover | One tap expands the cover into Now Playing. Playback and position continue unchanged. Only the ellipsis opens the track actions on tap. |
| Drag seek and volume, then adjust with VoiceOver | The track visibly expands without moving the control row; fill follows the finger. Seek commits once on release and the clock does not snap back. Volume is audible during adjustment. VoiceOver announces the control and resulting value. |
| Press Next/Previous, including repeated taps | One track action per tap; the symbol moves in the selected direction and settles without changing the tap target. With Reduce Motion, retain acknowledgement without repetitive movement. |
| Play wrapped, time-coded lyrics, then scroll them manually | The active line settles without rewrapping. Neighboring lines follow smoothly. Manual scroll temporarily suspends following. Tapping a line seeks and resumes following. A track with untimed lyrics shows plain text. |

## What counts as evidence

The simulator artifact includes `library-liquid.mp4` with synthetic word cues for the player transitions and `apple-player-interactions.xcresult` with the Classic and Liquid Glass tap tests. The tests seek through a lyric line, tap the small artwork in both panes, check the current title and playback position, and open the playlist sheet independently through the ellipsis.

Simulator captures establish the pictured layout and the scripted actions actually asserted by the fixture. They do **not** establish physical-touch behavior, audible volume/seek, fidelity to Apple's proprietary timing, or frame pacing on a phone. Record the model, OS, build, Low Power Mode and accessibility settings for device checks. To compare stutter rather than just appearance, profile equivalent Release-build interactions on the same physical phone using Instruments' Hitches/SwiftUI tracks; compare hitch time and long view-body updates, not the frame rate of a screen recording.

## Source decisions

- [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) and [Liquid Glass in SwiftUI](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views): group related glass controls and keep content legible; use native materials rather than applying a blur to every row.
- [Layout](https://developer.apple.com/design/human-interface-guidelines/layout) and [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility): distinguish full-bleed backgrounds from safe interactive regions, provide generous (typically 44-point) hit targets and support Dynamic Type.
- [Motion](https://developer.apple.com/design/human-interface-guidelines/motion) and [Sliders](https://developer.apple.com/design/human-interface-guidelines/sliders): direct manipulation should communicate state; decorative motion is not a substitute for a responsive control.
- [Optimize SwiftUI performance with Instruments](https://developer.apple.com/videos/play/wwdc2025/306/): use a trace to distinguish long view updates from render hitches.
