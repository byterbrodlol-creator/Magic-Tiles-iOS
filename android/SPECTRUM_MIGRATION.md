# Moving music and Weekly history from iOS to Android

Export two separate files on iOS, then copy them to storage the Android device can read:

1. Select the local audio option in the iOS cloud-backup screen and export a `.spectrum` backup. On Android select **Sources → Backups → Restore from Files → Merge**. Choose a private location: the archive is checked but not encrypted.
2. In iOS Weekly settings, export `SpectrumStatistics-Backup.zip`. On Android select **Settings → Weekly history backup → Import ZIP**. Choose **Merge** to retain unrelated history, or **Replace** only if you intend to remove the current Weekly history.

The music archive restores track edits, favorite marks, local audio when included, regular/custom original covers, separate lyric layers (current UI selects iOS's precedence), ordered playlist and imported-album entries, compatible custom-chart variants and game palettes. If your iOS backup included game attempts, the Android guest history can show them locally. Restored game attempts are never uploaded for account credit. Weekly's separate file restores the underlying listening intervals and skip reasons, not just totals; matching play UUIDs merge idempotently.

## Boundaries

- The iOS app's private iCloud container, provider logins/tokens, file bookmarks, TDLib sessions, and Apple or Spotify sign-in cannot be migrated by an archive. Export to a normal file yourself; connect the supported Android sources separately. Cloud-only entries are retained as metadata, not as playable audio.
- The shipped iOS `.spectrum` format does not include motion-artwork video. A still cover is not a motion asset.
- A file without local audio cannot recover audio that was never packaged. Some iOS formats or codec variants may require a compatible local file.
- Media is keyed by content on Android. Distinct iOS track UUIDs pointing to the same fingerprint are represented by one audio identity; duplicate list slots are not preserved. Android merges playlist members and retains unrelated rows rather than replacing the entire music library.
- Equivalent typed preferences can be applied; iOS-only player/lock screen renderer controls, complete queue/shuffle history, native provider descriptors, and all historical per-track game counters are not migrated. Music settings and visuals can take effect when the relevant screen/player is reopened. Profiles, server XP and credentials remain outside archive restore.
- The Android debug device fixture writes a synthetic archive at test time. No private listening database, audio or production account is required.

A host-side check generates the Swift SQLite schemas at runtime and exercises Android's merge SQL:

```sh
python3 android/qa/check_weekly_migration.py -v
```
