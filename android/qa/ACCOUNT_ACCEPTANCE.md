# Native account acceptance

The Android account client uses a fixed HTTPS Workers origin and never follows account redirects. The fixture constructor does not change the production singleton. These tests use no real logins, production credentials, accounts, social messages, or room requests.

Run against a booted emulator/device from `android/`:

```bash
./gradlew :app:connectedDebugAndroidTest \
  -Pandroid.testInstrumentationRunnerArguments.class=dev.magictiles.android.settings.AccountClientAcceptanceTest,dev.magictiles.android.settings.AndroidAccountVaultTest
```

- **AccountClientAcceptanceTest:** exact login/recovery/code/invite payloads; local reload; token origin and token refresh; one refresh for concurrent callers; session/owner mismatch and 401 handling; offline logout/revocation replay; outbox isolation and acceptance boundaries. The production client runs over an in-process fake transport and a per-test fixture vault. The same test class is runnable by JUnit on a host with an actual `org.json` implementation.
- **AndroidAccountVaultTest:** real encrypted `AtomicFile` with a disposable AndroidKeyStore alias and private no-backup directory; fresh client reopen, no plaintext on disk, no exported key, and recovery when only AtomicFile's legacy backup exists. It uses generated arbitrary token-shaped strings and a transport that fails on any unexpected request.

These scenarios do not prove official-service availability, a real recovery code's invalidation, Android/iOS identity interoperability, or invitation delivery and joining across two signed-in devices. Those require authorized test accounts and an end-to-end pass; they are not exercised by these fixtures.
