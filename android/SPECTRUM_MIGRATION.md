# Moving music and Weekly history from iOS to Android

Export two separate files on iOS, then copy them to storage the Android device can read:

1. Select the local audio option in the iOS cloud-backup screen and export a `.spectrum` backup. On Android select **Sources → Backups → Restore from Files → Merge**. Choose a private location: the archive is checked but not encrypted.
2. In iOS Weekly settings, export `SpectrumStatistics-Backup.zip`. On Android select **Settings → Weekly history backup → Import ZIP**. Choose **Merge** to retain unrelated history, or **Replace** only if you intend to remove the current Weekly history.

The music archive restores track edits, favorite marks, local audio when included, regular/custom original covers, separate lyric layers (current UI selects iOS's precedence), ordered playlist and imported-album entries, compatible custom-chart variants and game palettes. If your iOS backup included game attempts, the Android guest history can show them locally. Restored game attempts are never uploaded for account credit. Weekly's separate file restores the underlying listening intervals and skip reasons, not just totals; matching play UUIDs merge idempotently.

## Preview and recovery on Android

Local and remote files are verified before the merge dialog. The preview names new metadata-only entries and counts the files, playlists, maps, themes and local game attempts in the staged version. The restore uses that exact copy, even if a remote version or file changes while you read the preview.

A manual merge creates a local `Safety-…spectrum` version before changing data. It stays in **Sources → Backups** if the operation is interrupted. You can merge it to put previous metadata and local media back. A safety merge does not remove newly added entries, and all manual changes across library, art, gameplay and preferences are not a single transaction. Weekly history is separate and its SQLite merge/replace is transactional.

An authorized Android replica applies metadata edits, playlist membership and confirmed replica deletions in one SQLite transaction. If a database write fails, the whole batch rolls back; physical audio is retained. A failed remote upload doesn't reinterpret the successfully applied batch as fresh local changes: the local checkpoint is saved first, and a later sync can retry publishing it.

## Why automatic backups only run while the app is active

iOS's in-app Spectrum backup manager stops polling when its scene is inactive. iCloud/system storage may still transfer files in the background independently; that is not an in-app backup or replica job. Android likewise performs opted-in maintenance while the app is in use, only for the selected writable destination. Choosing an Android Files provider gives access only to the selected folder; whether that provider uploads the files while Magic Tiles is closed is its own decision.

The in-app Android fallback checks are currently every 15 minutes for replica sync and every 6 hours for automatic backup while the app stays active, or immediately from **Sync now** / **Save backup here**. This cadence is not yet the iOS behavior of debouncing active edits and polling the replica every 5 minutes. Android does not create persisted workers or send provider traffic after the app closes.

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
