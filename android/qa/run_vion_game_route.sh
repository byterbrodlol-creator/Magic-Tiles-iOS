#!/usr/bin/env bash
# Run only the signed VION game-route witness in a fresh offline Android 15 emulator.
set -euo pipefail
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_SERIAL=emulator-5554
out="${RUNNER_TEMP:?}/vion-game-art"
fixture="$RUNNER_TEMP/vion-game-input"
apk=android/app/build/outputs/apk/debug/app-debug.apk
tests=android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk
pkg=dev.magictiles.android
mkdir -p "$out"
sha256sum "$apk" "$tests" >"$out/apks.sha256"
git rev-parse HEAD HEAD:android/app/src/main >"$out/source.txt"
emulator -version >"$out/emulator-version.txt" 2>&1
adb start-server
emulator -avd vion-game-qa -port 5554 -accel on -no-window -no-boot-anim -no-snapshot -no-audio -no-metrics   -timezone Etc/UTC -gpu swiftshader -feature -Vulkan </dev/null >"$out/emulator.log" 2>&1 &
emu=$!
stage=emulator-start
offline_status(){
  local airplane wifi default
  airplane=$(timeout 8 adb shell settings get global airplane_mode_on | tr -d '\r') || return 1
  wifi=$(timeout 8 adb shell cmd wifi status | tr -d '\r') || return 1
  default=$(timeout 8 adb shell dumpsys connectivity | tr -d '\r' | awk '/^[[:space:]]*Active default network: /{sub(/^[[:space:]]*/, ""); print}') || return 1
  printf '%s %s airplane=%s wifi=%q %s\n' "$(date -u '+%FT%TZ')" "$stage" "$airplane" "$wifi" "$default" >>"$out/offline-state.txt"
  [[ "$airplane" == 1 && "$wifi" == *"Wifi is disabled"* && "$default" == "Active default network: none" ]]
}
cleanup(){
  local status=$?
  trap - EXIT
  set +e
  { date -u; ps -p "$emu" -o pid,stat,rss,etime,comm; free -m; timeout 5 adb devices -l; } >"$out/runner-state.txt" 2>&1
  if kill -0 "$emu" 2>/dev/null; then
    timeout 6 adb logcat -b crash -d >"$out/crash.log" 2>&1
    timeout 5 adb emu kill || kill "$emu"
  fi
  wait "$emu" 2>/dev/null
  printf 'runner_status=%s emulator_status=%s last_stage=%s\n' "$status" "$?" "$stage" >>"$out/runner-state.txt"
  exit "$status"
}
trap cleanup EXIT
booted=0
for _ in {1..100}; do
  kill -0 "$emu" || exit 1
  if [[ "$(timeout 10 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]] &&
     timeout 8 adb shell service check phone | tr -d '\r' | grep -Fxq 'Service phone: found'; then
    booted=1; break
  fi
  sleep 3
done
[[ "$booted" == 1 ]] || { echo 'Fresh AVD did not boot' >&2; exit 1; }
stage=offline-preflight
[[ "$(timeout 8 adb shell getprop ro.build.version.sdk | tr -d '\r')" == 35 ]] || { echo 'Expected Android API 35' >&2; exit 1; }
{
  timeout 8 adb shell getprop ro.build.fingerprint
  timeout 8 adb shell getprop ro.product.cpu.abi
  timeout 8 adb shell cmd connectivity airplane-mode enable
  timeout 8 adb shell svc wifi disable
  timeout 8 adb shell svc data disable
} >"$out/device.txt" 2>&1
# Read actual device connectivity, not an immediately returned user-preference value.
# Require two successive offline samples before putting any app on the fresh AVD.
stable=0
for _ in {1..30}; do
  if offline_status; then
    stable=$((stable+1))
    [[ "$stable" == 2 ]] && break
  else
    stable=0
  fi
  sleep 2
done
[[ "$stable" == 2 ]] || { cat "$out/offline-state.txt" >&2; echo 'No stable offline state, refusing APK install' >&2; exit 1; }
stage=apk-install
if adb shell pm path "$pkg" | grep -q '^package:'; then echo 'Expected a fresh AVD' >&2; exit 1; fi
adb shell input keyevent 82
adb install "$apk"
adb install "$tests"
stage=fixture-staging
adb shell "run-as $pkg mkdir -p files/vion-game-qa"
for name in ios-export.vion selection-goldens.json; do
  adb shell -T "run-as $pkg sh -c 'cat >files/vion-game-qa/$name'" <"$fixture/$name"
  adb shell -T "run-as $pkg cat files/vion-game-qa/$name" | cmp "$fixture/$name"
done
cp "$fixture/selection-goldens.json" "$out/"
stage=art-route
offline_status || { echo "Offline state was lost before ART" >&2; exit 1; }
set +e
timeout 500 adb shell am instrument -w -r -e vionGameRoute 1 -e class \
  "$pkg.game.NativeVionGameRouteTest" "$pkg.test/androidx.test.runner.AndroidJUnitRunner" | tee "$out/instrumentation.txt"
art_status=${PIPESTATUS[0]}
set -e
for name in game-selection.json no-stale-tiles.json ready-exit-probe.json board-observer.log; do
  if adb shell "run-as $pkg test -f files/vion-game-qa/$name"; then
    adb shell -T "run-as $pkg cat files/vion-game-qa/$name" >"$out/$name"
  fi
done
stage=receipt-validation
offline_status || { echo "Offline state was lost during ART" >&2; exit 1; }
[[ "$art_status" == 0 ]]
tr -d '\r' <"$out/instrumentation.txt" | grep -Fx 'OK (3 tests)'
python3 - "$out" <<'PY'
import json
from pathlib import Path
import sys
out = Path(sys.argv[1])
raw = (out / "instrumentation.txt").read_text()
assert raw.count("INSTRUMENTATION_STATUS_CODE: 0\n") == 3, "Expected three real passing ART cases"
assert all(f"INSTRUMENTATION_STATUS_CODE: {n}\n" not in raw for n in (-1, -2, -3, -4)), "No fail/skip allowed"
receipt = json.loads((out / "game-selection.json").read_text())
assert [r["role"] for r in receipt["observedRoutes"]] == [
    "adaptive-normal-authored", "adaptive-hard-generated-wrong-difficulty", "phonon-normal-authored",
    "phonon-normal-generated-wrong-bank"]
assert len({r["observed"]["chartKey"] for r in receipt["observedRoutes"]}) == 4
empty = json.loads((out / "no-stale-tiles.json").read_text())
assert empty["hardMissingRemainedInSongChooser"] and empty["noNewScoreRow"]
observer=(out / "board-observer.log").read_text()
assert observer.count("natural MISS ") == 4, "Expected four actual recorded finish transitions"
assert "Ready on playable Silent Normal" in observer
assert "Ready Exit physically returned to menu" in observer
exit_probe=json.loads((out / "ready-exit-probe.json").read_text())
assert exit_probe["physicallyReturnedToMenu"]
assert {0, 1}.issubset({event["action"] for event in exit_probe["windowDeliveredEvents"]})
assert "Blocked invalid Hard; showed chooser and unchanged guest rows" in observer
PY
