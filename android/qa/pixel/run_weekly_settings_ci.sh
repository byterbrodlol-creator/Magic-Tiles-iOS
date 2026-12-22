#!/usr/bin/env bash
# This captures closed Settings only; it never invokes a system file picker.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${ANDROID_HOME:?}" "${ANDROID_AVD_HOME:?}" "${PAIR_ANDROID_SHA:?}"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_SERIAL=emulator-5554
root="$RUNNER_TEMP/weekly-settings-pair"
apk="$RUNNER_TEMP/weekly-settings-apks/Magic-Tiles-Android-debug.apk"
testapk="$RUNNER_TEMP/weekly-settings-apks/app-debug-androidTest.apk"
adb start-server
emulator -avd weekly-pair -port 5554 -accel on -no-window -no-boot-anim -no-snapshot -no-audio -no-metrics -gpu swiftshader -feature -Vulkan </dev/null >"$root/emulator.log" 2>&1 &
owner=$!
cleanup(){
  local status=$?
  trap - EXIT
  set +e
  if kill -0 "$owner" 2>/dev/null; then
    if [[ "$status" != 0 ]]; then timeout 8 adb logcat -b crash -d >"$root/device-crash.log" 2>&1; fi
    timeout 6 adb emu kill || kill "$owner" 2>/dev/null
    for _ in {1..5}; do kill -0 "$owner" 2>/dev/null || break; sleep 1; done
    if kill -0 "$owner" 2>/dev/null; then kill -KILL "$owner"; fi
    wait "$owner" 2>/dev/null
  else
    wait "$owner" 2>/dev/null
    printf 'Emulator exited before cleanup: %s\n' "$?" >"$root/emulator-status.txt"
  fi
  exit "$status"
}
trap cleanup EXIT
booted=0
for _ in {1..100}; do
  kill -0 "$owner" 2>/dev/null || { tail -70 "$root/emulator.log"; exit 1; }
  if [[ "$(timeout 8 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then booted=1; break; fi
  sleep 3
done
[[ "$booted" == 1 ]]
bash android/qa/pixel/run_android_weekly_pair.sh "$apk" "$testapk" "$root/pair" "$PAIR_ANDROID_SHA"
python3 -B android/qa/pixel/check_settings_presentation.py "$root/pair/input/paired-spec.json" "$root/pair/android"
if [[ "${PAIR_AVATAR_DISPLAY_TEST:-0}" == 1 ]]; then
  # Same real JPEG copied earlier by the paired fixture, not a local fallback.
  adb shell am instrument -w -r -e pairedWeeklyAvatar 1 \
    -e class dev.magictiles.android.settings.ProfileAvatarDisplayDecoderTest \
    dev.magictiles.android.test/androidx.test.runner.AndroidJUnitRunner | tee "$root/avatar-decoder-instrumentation.log"
  grep -Eq '^OK \(3 tests\)' "$root/avatar-decoder-instrumentation.log"
  test "$(grep -c '^INSTRUMENTATION_STATUS_CODE: 0' "$root/avatar-decoder-instrumentation.log")" = 3
  if grep -Eq 'INSTRUMENTATION_FAILED|FAILURES!!!|Process crashed' "$root/avatar-decoder-instrumentation.log"; then exit 1; fi
fi
python3 android/qa/pixel/pixel_gate.py "$root/pair/input/paired-spec.json" "$root/pair/ios" "$root/pair/android" "$root/results"
