# Spectrum V19 release verification

This branch integrates the native player with the Telegram/Archive music sources. Use the attached Spectrum V19 demo as the visual reference; never use its placeholder catalog as a source of tracks.

## Before publishing

- Check the exact branch SHA and verify there is one standard IPA. Check that the release version and build in Info.plist match GitHub Actions and Codemagic.
- Compare native simulator images/video against V19: persistent mode panel, Vinyl and Spectrum, visible PCM-derived waveform vs seek rail, Library, Settings, Queue. Read the capture marker and screenshot checker; passing a build is not sufficient.
- On a physical iPhone, record tap vs full hold, release just before 650 ms, drag beyond 24 pt and back, fast repeated input, Low Power and Reduce Motion, two orientations/size classes where supported, and startup mode on a cold launch after onboarding.
- Verify swipe cancellation and repeated switching, active waveform seek, accurate time and LRC seek/pause/resume, queue ordering and uninterrupted listening during mode switches. Check no overlap with gameplay audio.
- On a signed test device, use an authorized Telegram account and an allowed recording: phone/code/2FA if applicable, subscription confirmation, inline search, message edited into audio, artwork, Play and Save, cancellation and retry. Never capture credentials or a phone number in recordings.
- Confirm Archive search and audio access separately, progress, license-gated import, local playback, Adaptive/Phonon generation, and no existing multiplayer regression.

The synthetic simulator fixture exercises local PCM and UI presentation. It does not sign in to Telegram, use actual iPhone touch input or measure on-device performance.
