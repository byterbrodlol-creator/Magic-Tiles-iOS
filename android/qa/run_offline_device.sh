#!/usr/bin/env bash
# Keep the booted emulator, smoke, and instrumentation under one step and one PID owner.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${ANDROID_HOME:?}" "${ANDROID_AVD_HOME:?}"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_SERIAL=emulator-5554
capture="$RUNNER_TEMP/port-captures"
apk_dir="$RUNNER_TEMP/android-apk"
apk="$apk_dir/Magic-Tiles-Android-debug.apk"
tests="$RUNNER_TEMP/android-tests/app-debug-androidTest.apk"
pkg=dev.magictiles.android
mkdir -p "$capture"
exec 3>"$capture/runner-diagnostics.txt"

host_status(){
  date -u '+%Y-%m-%dT%H:%M:%SZ'
  ps -p "$emu" -o pid,stat,rss,etime,comm || true
  free -m || true
  timeout 4 adb devices || true
}
cleanup(){
  local rc=$? child_rc=0
  trap - EXIT
  set +e
  if [[ -n "${watcher:-}" ]]; then kill "$watcher" 2>/dev/null; wait "$watcher" 2>/dev/null; fi
  host_status >&3 2>&1
  if kill -0 "$emu" 2>/dev/null; then
    echo 'qemu still running at cleanup' >&3
    if [[ "$rc" != 0 ]]; then timeout 8 adb logcat -b crash -d >"$capture/crash-buffer-last.txt" 2>&1; fi
    timeout 6 adb emu kill >&3 2>&1 || kill "$emu" 2>/dev/null
    for _ in {1..5}; do kill -0 "$emu" 2>/dev/null || break; sleep 1; done
    if kill -0 "$emu" 2>/dev/null; then
      echo 'terminating only the owned qemu after graceful cleanup timed out' >&3
      kill -KILL "$emu" 2>/dev/null
    fi
    wait "$emu" 2>/dev/null
  else
    wait "$emu" 2>/dev/null; child_rc=$?
    printf 'qemu exited before cleanup; wait_status=%s\n' "$child_rc" >&3
  fi
  if [[ "$rc" != 0 ]]; then
    timeout 6 sudo dmesg --color=never 2>/dev/null | grep -Ei 'oom-kill|out of memory|killed process|qemu.*(segfault|error)' | tail -25 >&3
  fi
  exit "$rc"
}

(cd "$apk_dir" && sha256sum -c SHA256SUMS)
adb start-server
# Use the current software renderer and GLES for this GLES-only UI smoke.
emulator -avd port-check -port 5554 -accel on -no-window -no-boot-anim -no-snapshot -no-audio -no-metrics -gpu swiftshader -feature -Vulkan </dev/null >"$RUNNER_TEMP/emulator.log" 2>&1 &
emu=$!
trap cleanup EXIT
(
  while kill -0 "$emu" 2>/dev/null; do host_status; sleep 6; done
  printf '%s observed emulator PID disappear\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
) >&3 2>&1 &
watcher=$!
booted=0
for _ in {1..120}; do
  kill -0 "$emu" 2>/dev/null || { tail -100 "$RUNNER_TEMP/emulator.log"; exit 1; }
  if [[ "$(timeout 10 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; then booted=1; break; fi
  sleep 3
done
[[ "$booted" == 1 ]] || { tail -100 "$RUNNER_TEMP/emulator.log"; exit 1; }

smoke=0
instrument=0
python3 android/qa/device_smoke.py "$apk" "$capture" || smoke=$?
printf 'smoke_exit=%s\n' "$smoke" >&3
if [[ "$(timeout 6 adb get-state 2>/dev/null)" == device ]]; then
  if ! adb shell pm path "$pkg" | grep -q '^package:'; then adb install "$apk" || instrument=$?; fi
  if [[ "$instrument" == 0 ]]; then adb install "$tests" || instrument=$?; fi
  if [[ "$instrument" == 0 ]]; then adb shell am force-stop "$pkg" || instrument=$?; fi
  if [[ "$instrument" == 0 ]]; then
    adb shell am instrument -w -r "$pkg.test/androidx.test.runner.AndroidJUnitRunner" | tee "$capture/instrumentation.txt" || instrument=$?
    grep -Eq '^OK \([1-9][0-9]* tests?\)' "$capture/instrumentation.txt" || instrument=1
    if grep -Eq 'INSTRUMENTATION_FAILED|FAILURES!!!|Process crashed' "$capture/instrumentation.txt"; then instrument=1; fi
  fi
else
  echo 'Instrumentation did not run: Android emulator transport was unavailable.' | tee "$capture/instrumentation.txt"
  instrument=1
fi
printf 'instrumentation_exit=%s\n' "$instrument" >&3
[[ "$smoke" == 0 && "$instrument" == 0 ]]
