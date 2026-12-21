# Magic Tiles for Android

Native Kotlin/Jetpack Compose client for Android 8+ (API 26). Music playback and media controls use Media3; Adaptive and Phonon chart generation run on-device. The iOS app, server, and iOS release pipeline remain unchanged.

## Build and verification

With JDK 17, Android SDK 35, Build Tools 35.0.0, NDK 27.2.12479018 and CMake 3.22.1 installed:

```sh
cd android
./gradlew :app:assembleDebug :app:testDebugUnitTest :app:assembleDebugAndroidTest :app:lintDebug
./gradlew :app:connectedDebugAndroidTest
```

On GitHub Actions, the Android workflow publishes a debug-signed APK and runs first launch, settings/recap, local music, and the instrumentation tests on an Android 15 emulator. A debug APK is not a Play Store release.

## Optional integrations

- The standard build contains Adaptive and Phonon 2 (shared C++ engine plus Basic Pitch) and can read verified Phonon/Ensemble match charts. An extended build with the separately prepared, verified HTDemucs asset can generate stem-aware maps on supported devices. See [model preparation](scripts/prepare-phonon3.py). The app does not download the model by itself.
- Telegram and account-backed services require the applicable account and provider registration. Users supply public app IDs where the provider requires them. No production credentials are bundled.
- Direct MEGA sign-in is disabled; use a folder exposed through Android Files. See the [MEGA transport verification gate](optional/mega/README.md).
- Android uses its own media controls, system picker, file sharing, and Keystore. It does not expose Apple's private iCloud container or iOS-only lock-screen motion artwork.

See [connected source registration and migration](CONNECTED_SOURCES.md) for provider setup. See the [parity acceptance ledger](PORT_PARITY.md) for what still requires live accounts, physical devices, or cross-platform comparison.
