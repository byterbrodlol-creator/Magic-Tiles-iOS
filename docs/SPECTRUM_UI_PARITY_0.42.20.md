# Spectrum UI parity — 0.42.20

Base: successful 0.42.19 main (757fc5c). Scope: UI only.

## Acceptance on iPhone
- [ ] Switch all segmented controls repeatedly; verify a single sliding/morphing marker and responsive toggle knob spring (Reduce Motion respected).
- [ ] Drag and tap custom sliders (volume, vibration, particles, lyrics, avatar crop and calibration); verify exact range/step persistence and VoiceOver adjustment.
- [ ] Open song statistics, Edit song: About / Lyrics / Cover; test splitting artist/title, real recognition, lookup, photo, restore cover, cancel/save and status.
- [ ] Edit profile: expand Background effects; no rounded legacy header, visible selection animation; avatar and personal effects preserved.
- [ ] Multiplayer entry and lobby: verify code, invitations, 2–4 users, track selection, engine choices, Ensemble restrictions, readiness, transfer, results and leaving.
- [ ] Friends/Notifications: full-screen Spectrum; check empty, loaded, requests, blocked, invite, profile portal and back.
- [ ] Scroll long screens: header remains above scroll content; verify no overlap with status bar/Dynamic Island or keyboard.
- [ ] Legacy retains functional routes. No engine/server changes.

Static source changes alone are not proof of visual parity or runtime animation. Native build and real-device comparison are required. Timed lyric mismatch seen in screenshot is not diagnosed yet; existing parser unchanged.
