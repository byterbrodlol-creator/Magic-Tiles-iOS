# Telegram album transfer progress

Source audit: tested Android `8df7b87d27a6c08bafccd643dfa80870755c69a3` and iOS tag `native-v0.45.12`. The latter's `Tests/SpectrumVisualFixture.swift` `TelegramLayoutFixture` feeds the last of ten synthetic album files with 1/8…7/8 progress, then Saved, and checks a stable viewport/Back-to-search position. This is a deterministic iOS fixture, not evidence that iOS handles live Telegram delays identically.

Android's transfer loop can clear the shared progress sample in its cleanup while the screen-owned album batch is still committing the downloaded track to the collection. With nine saved and an active file at 7/8, the former Android display sent the album rail from 98.75% back to 90%, and the file border from 87.5% back to zero, before settlement. Neither progress should rewind just because that file stops reporting while finalization is in progress.

The display now retains only the last finite sample for the currently visible runner, attempt, message, file and valid source/account. It drops the receipt when the origin changes or the row stops downloading. Retry and another file do not inherit that receipt. The final count, not the progress sample, decides whether the album reaches 100%. Cancel/error show committed tracks only; missing expected files and an empty collection never claim completion. This does not change loading permissions, provider requests, retry/cancel behavior, layout, or iOS.

Run `bash android/qa/test_telegram_progress_receipt.sh` for the network-free proof using the production JVM reducer, and `TelegramBatchTest` for project unit coverage. Neither test runs a real bot or measures actual frame timing/pixel equivalence on Android.
