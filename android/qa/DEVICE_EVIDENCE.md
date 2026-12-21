# Interpreting Android device evidence

The offline device harness checks the signed archive digest and resolves the installed package's actual launcher entry before launching it. An implicit shell intent is not a valid test of a MAIN/LAUNCHER-only filter. It checks the generated recording's title and playing state within Magic Tiles' own media session, not that any app happens to be playing.

`smoke.json` binds successful screen capture and interaction evidence to the exact APK, Android model and OS. The Android instrumentation output is evaluated separately, and can succeed or fail even if the UI smoke does not. A failure screenshot is diagnostic only; it is not acceptance evidence or necessarily an app image.

None of these results verifies physical handset latency, account sign-in, a mixed-device match or exact iOS visual parity.
