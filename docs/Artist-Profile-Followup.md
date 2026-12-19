# Artist profile device follow-up

This work follows the recording from Telegram into the Music Library; music audio is never downloaded from the metadata or lyrics catalogues. Apple previews are short, separately identified promotional streams with a visible official iTunes Store badge and attribution; they do not enter the offline queue.

## Device acceptance checklist

1. With a free Telegram account already connected, open **Noize MC → Последний альбом → Get All**. Deezer's public catalogue identifies the 2015-01-01 release as album `428168987` (20 tracks). Check that the private bot chat receives the album and the app only invokes its **Get All** action, not **Download ZIP**. Match imported tracks to the album and report missing/protected tracks as partial rather than complete. Repeat with an unavailable release and after cancelling mid-transfer; no substitute tracks should be imported.
2. Search for a track in Telegram inside the app. Check covers before selection, after resolving the audio, and after reopening the library. An unmatched result must keep the generic cover rather than taking an adjacent result's artwork.
3. For an imported song with plain lyrics, open the player lyrics screen and use the synced-lyrics download. Test an exact recording, a wrong-length live recording, and offline behavior. The wrong recording or a failed lookup must leave the existing text unchanged. Test word mode while playing, paused, and after seeking: a line cue is distinct from a genuinely timed word cue.
4. Open an artist from a cold start. Confirm the progress rail and portrait transition, then open a separately attributed iTunes preview and test Play, Pause, close, and leaving the app. With Reduce Motion on, loading still has a visible cue and the portrait should not zoom. Confirm that the shared mini-player remains available while browsing.

Native CI compiles and packages the unsigned test IPA; its existing simulator fixtures are not a live Telegram, LRCLIB, or iTunes playback test. Use a configured iPhone for the checks above.
