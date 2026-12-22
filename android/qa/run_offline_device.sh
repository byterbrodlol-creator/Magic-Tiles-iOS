#!/usr/bin/env bash
# Each CI lane boots and owns a fresh emulator; SAF cannot suppress ART or visual evidence.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${ANDROID_HOME:?}" "${ANDROID_AVD_HOME:?}"
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_SERIAL=emulator-5554
lane="${1:?expected saf, art, art-targeted, or visuals}"
case "$lane" in saf|art|art-targeted|visuals) ;; *) echo 'Unknown offline lane' >&2; exit 2 ;; esac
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

printf 'lane=%s\nsystem_image=%s\n' "$lane" "${ANDROID_TEST_IMAGE:?}" >&3
if [[ "${CLASSIC_PRODUCT_CHECKS:-0}" == 1 ]]; then
  {
    printf 'lane=%s\nsystem_image=%s\n' "$lane" "$ANDROID_TEST_IMAGE"
    for prop in ro.product.manufacturer ro.product.model ro.product.device ro.build.fingerprint ro.build.version.release ro.build.version.sdk ro.product.cpu.abi ro.kernel.qemu; do
      printf '%s=' "$prop"; adb shell getprop "$prop"
    done
  } >"$capture/device-provenance.txt"
fi
case "$lane" in
  saf)
    # Full genuine Android document picker + production import/playback is still required.
    python3 android/qa/device_smoke.py "$apk" "$capture"
    test -s "$capture/smoke.json"
    ;;
  visuals)
    # Separate fresh emulator, honest guest/empty production UI, explicitly no SAF or playback.
    python3 android/qa/device_smoke.py "$apk" "$capture" --views-only
    test -s "$capture/empty-visual-evidence.json"
    ;;
  art|art-targeted)
    # No public storage picker or shared app state from either visual lane.
    offline=0
    for _ in {1..35}; do
      if timeout 8 adb shell service check phone 2>/dev/null | tr -d '\r' | grep -Fxq 'Service phone: found' &&
         timeout 8 adb shell cmd connectivity airplane-mode enable &&
         timeout 8 adb shell svc wifi disable && timeout 8 adb shell svc data disable &&
         [[ "$(timeout 8 adb shell settings get global airplane_mode_on 2>/dev/null | tr -d '\r')" == 1 ]]; then
        offline=1; break
      fi
      sleep 2
    done
    [[ "$offline" == 1 ]] || { echo 'Fresh AVD never became verifiably offline; not installing app.' >&2; exit 1; }
    if adb shell pm path "$pkg" | grep -q '^package:'; then echo 'Expected a fresh AVD' >&2; exit 1; fi
    adb install "$apk"
    adb install "$tests"
    adb shell am force-stop "$pkg"
    suite=()
    fixture_flags=()
    if [[ "${MEASURED_PRODUCT_FIXTURES:-0}" == 1 ]]; then
      fixture="$RUNNER_TEMP/measured-product-fixtures"
      (cd "$fixture" && sha256sum -c SHA256SUMS)
      adb shell "run-as $pkg mkdir -p files/parity-weekly/input/weekly-native-art files/measured-product-qa"
      adb shell -T "run-as $pkg sh -c 'cat >files/parity-weekly/input/weekly-native-art/weekly-art-50.jpg'" <"$fixture/weekly-art-50.jpg"
      for file in adaptive-stereo.wav ios-adaptive-stereo.json; do
        adb shell -T "run-as $pkg sh -c 'cat >files/measured-product-qa/$file'" <"$fixture/$file"
      done
      fixture_flags=(-e pairedWeeklyAvatar 1 -e measuredProductFixtures 1)
    fi
    if [[ "$lane" == art-targeted ]]; then
      cases=(
        "$pkg.library.LibraryRecentHistoryTest#onlyActualPlayedStartsAndResumesBecomeRecent"
        "$pkg.player.ApplePlayerActionsTest#appleMiniLongPressAndPlayerOverflowShareActionsAndQueuePlayNextMovesRealSession"
        "$pkg.settings.ProfileWeeklyDoorwayUiTest#guestAndSettingsUseOneProductionReportButKeepIndependentSelectedWeeks"
        "$pkg.settings.ProfileWeeklyDoorwayUiTest#ios26SettingsBackClosesAfterTheDoorwayIsReenabledWithoutAProfilePortal"
        "$pkg.player.PlaybackThreadOwnershipTest#connectedSnapshotUpdatesFromIoKeepQueueOrderAndNoWritesAfterRelease"
      )
      if [[ "${MEASURED_PRODUCT_FIXTURES:-0}" == 1 ]]; then
        cases+=(
          "$pkg.settings.ProfileAvatarDisplayDecoderTest#receivedLargeJpegDisplaysAtOriginalDimensionsButAllocationStaysBounded"
          "$pkg.settings.ProfileAvatarDisplayDecoderTest#dimensionsEncodedBytesAndMalformedInputsFallBackSafely"
          "$pkg.settings.ProfileAvatarDisplayDecoderTest#untouchedPinnedNativeAvatarDecodesInsteadOfShowingInitials"
          "$pkg.game.AdaptiveStereoProductionTest#productionDecodedStereoMatchesEveryOriginalNativeNoteAtAllFourLevels"
        )
      fi
      if [[ "${CLASSIC_PRODUCT_CHECKS:-0}" == 1 ]]; then
        cases+=(
          "$pkg.library.ClassicLibraryChromeTest#albumAndFavoritesAreOutlineButDockLibraryStackIsFilled"
          "$pkg.library.ClassicLibraryChromeTest#classicDockBlocksCoveredAlbumWithoutCapturingMiniControl"
          "$pkg.library.ClassicLibraryChromeTest#classicUnderlayRecordsChildPixelsRatherThanOnlyPaintingTheForeground"
          "$pkg.library.LibraryAlbumNavigationTest#classicHomeAlbumBackRefreshesEqualAndDifferentMembership"
        )
      fi
      printf -v selection '%s,' "${cases[@]}"
      # Quote the comma-separated class selection only for the remote shell, whose # tokens are JUnit method filters.
      suite=(-e class "'${selection%,}'")
    fi
    adb shell am instrument -w -r "${fixture_flags[@]}" "${suite[@]}" "$pkg.test/androidx.test.runner.AndroidJUnitRunner" | tee "$capture/instrumentation.txt"
    if [[ "$lane" == art-targeted ]]; then
      summary="OK (${#cases[@]} tests)"
      tr -d '\r' < "$capture/instrumentation.txt" | grep -Fx "$summary"
      python3 - "$capture/instrumentation.txt" "${cases[@]}" <<'PY_STATUS'
import sys
from pathlib import Path

status = {}
results = []
for line in Path(sys.argv[1]).read_text().splitlines():
    if line.startswith("INSTRUMENTATION_STATUS: ") and "=" in line:
        k, v = line.split(": ", 1)[1].split("=", 1)
        status[k] = v
    if line.startswith("INSTRUMENTATION_STATUS_CODE: "):
        code = int(line.split(": ", 1)[1])
        if code <= 0:
            results.append((code, status.get("class", "") + "#" + status.get("test", "")))
        status.clear()
expected = sorted((0, case) for case in sys.argv[2:])
if sorted(results) != expected:
    raise SystemExit(f"Expected each named ART case to complete without a skip, got {results}")
PY_STATUS
    else
      grep -Eq '^OK \([1-9][0-9]* tests?\)' "$capture/instrumentation.txt"
    fi
    if grep -Eq 'INSTRUMENTATION_FAILED|FAILURES!!!|Process crashed' "$capture/instrumentation.txt"; then exit 1; fi
    ;;
esac
