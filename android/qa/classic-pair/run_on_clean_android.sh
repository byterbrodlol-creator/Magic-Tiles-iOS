#!/usr/bin/env bash
# One exact-media QA capture on a fresh Android 15 emulator. No file picker or account actions.
set -euo pipefail
: "${RUNNER_TEMP:?}" "${ANDROID_HOME:?}" "${ANDROID_AVD_HOME:?}" "${IOS_CLASSIC_OUTER_SHA:?}" "${IOS_CLASSIC_INNER_SHA:?}"
export ANDROID_SERIAL=emulator-5554
export PATH="$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
repo="$PWD"
tools="$repo/android/qa/classic-pair"
site="$RUNNER_TEMP/classic-android-evidence"
stage="$RUNNER_TEMP/classic-verified-assets"
archive="$RUNNER_TEMP/native-classic.zip"
app="$repo/android/app/build/outputs/apk/debug/app-debug.apk"
tests="$repo/android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk"
signer="$ANDROID_HOME/build-tools/35.0.0/apksigner"
mkdir -p "$site" "$stage"
progress="$site/stage-status.txt"
printf '%s\n' 'authenticating-native-fixture' >>"$progress"
python3 -B "$tools/stage_native_classic.py" "$archive" "$IOS_CLASSIC_OUTER_SHA" "$IOS_CLASSIC_INNER_SHA" "$stage" >"$site/native-input-receipt.json"
for f in "$app" "$tests"; do
  test -s "$f"
done
"$signer" verify --verbose --print-certs "$app" >"$stage/app-public-signature.txt"
"$signer" verify --verbose --print-certs "$tests" >"$stage/test-public-signature.txt"
read_digest() { sed -n 's/^Signer #1 certificate SHA-256 digest: //p' "$1"; }
app_signer="$(read_digest "$stage/app-public-signature.txt")"
test_signer="$(read_digest "$stage/test-public-signature.txt")"
[[ "$app_signer" =~ ^[0-9a-f]{64}$ && "$app_signer" == "$test_signer" ]]
apk_sha="$(sha256sum "$app" | cut -d' ' -f1)"
tests_sha="$(sha256sum "$tests" | cut -d' ' -f1)"
[[ "$apk_sha" =~ ^[0-9a-f]{64}$ && "$apk_sha" != 79f7db4856ed46e3ffb564b7e914fe6cffe2e7285c72bcae035e52caacae85c3 ]]
head="$(git rev-parse HEAD)"
python3 - "$site/build-apk-receipt.json" "$head" "$apk_sha" "$tests_sha" "$app_signer" <<'PY'
import json,sys
from pathlib import Path
target,head,app,test,signer=sys.argv[1:]
Path(target).write_text(json.dumps({
    "scope":"ephemeral QA-only app+test APKs; not the released user debug binary; not an update",
    "greenProductionReference":"0f4ecc8d070a49628074c26cd6a1c195af730804",
    "greenAppSourceTree":"305e9da116ab89735fc5298755c21d624fbdc63b",
    "jointAppSourceTree":"26887dd21595e627c4f8198784a345a39a6942be",
    "classicUnderlayCandidate":"cd9285772b3dc4aa6919a58f0fbd49b9f8ece79e",
    "successfulCombinedClassicQaHead":"f34ba86e7c04e114aaae5b217750dda818b4af9a",
    "playerStatus":"verified separately by 50953335714; not replayed in this Library-only QA workflow",
    "classicLibraryCandidate":"99979f73a6b42d3f9d9ba002304baa6de67b315e",
    "classicPlayerCandidate":"f45211532a562179cc82fc23b4de72ee5688cc00",
    "replayBase":"17ba50274327349b588fa8b063fe83aaa21f854e",
    "qaHead":head,"newQaApkSha256":app,"newQaTestApkSha256":test,"matchingPublicCertSha256":signer,
    "signedUserApkWasNotUsedOrModified":True,"testSeeding":"explicit synthetic copy via production Library import and bookmark APIs; no SAF",
},indent=2)+"\n")
PY
printf '%s\n' 'boot-clean-api35' >>"$progress"
adb start-server
emulator -avd classic-paired -port 5554 -accel on -no-window -no-boot-anim -no-snapshot -no-audio -no-metrics   -timezone Etc/UTC -gpu swiftshader -feature -Vulkan </dev/null >"$site/emulator.log" 2>&1 &
emu=$!
cleanup(){
  local st=$? child=0
  trap - EXIT
  set +e
  adb devices >"$site/adb-final.txt" 2>&1
  if kill -0 "$emu" 2>/dev/null; then
    if [[ "$st" != 0 ]]; then timeout 8 adb logcat -b crash -d >"$site/android-crash-at-failure.txt" 2>&1; fi
    timeout 6 adb emu kill || kill "$emu" 2>/dev/null
    for _ in {1..5}; do kill -0 "$emu" 2>/dev/null || break; sleep 1; done
    if kill -0 "$emu" 2>/dev/null; then kill -KILL "$emu" 2>/dev/null; fi
    wait "$emu" 2>/dev/null
  else
    wait "$emu" 2>/dev/null; child=$?
    printf 'QEMU process exited before cleanup: %s\n' "$child" >"$site/emulator-exit.txt"
  fi
  exit "$st"
}
trap cleanup EXIT
ready=0
for _ in {1..105}; do
  kill -0 "$emu" 2>/dev/null || { tail -80 "$site/emulator.log"; exit 1; }
  if [[ "$(timeout 8 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]] &&
     timeout 8 adb shell service check phone | tr -d '\r' | grep -Fxq 'Service phone: found' &&
     timeout 8 adb shell cmd connectivity airplane-mode enable &&
     timeout 8 adb shell svc wifi disable && timeout 8 adb shell svc data disable &&
     [[ "$(timeout 8 adb shell settings get global airplane_mode_on 2>/dev/null | tr -d '\r')" == 1 ]]; then
    ready=1; break
  fi
  sleep 3
done
[[ "$ready" == 1 ]]
{
  printf 'runner_image=system-images;android-35;default;x86_64\n'
  for prop in ro.product.manufacturer ro.product.model ro.build.fingerprint ro.build.version.release ro.build.version.sdk ro.product.cpu.abi ro.kernel.qemu persist.sys.timezone; do
    printf '%s=' "$prop"; adb shell getprop "$prop"
  done
  adb shell settings get global airplane_mode_on
  adb shell date +%z
} >"$site/device-provenance.txt"
printf '%s\n' 'real-library-loaded-and-mini-transport' >>"$progress"
python3 -B "$tools/run_library_pair.py" library-classic "$stage/same-build-library-classic-assets.zip" "$IOS_CLASSIC_INNER_SHA"   --repo "$repo" --android-commit "$head" --apk "$app" --apk-sha256 "$apk_sha" --test-apk "$tests" --test-apk-sha256 "$tests_sha"   --out "$site/library"
timeout 12 adb shell dumpsys window displays >"$site/library/android-window-insets.txt"
printf '%s\n' 'actual-last-library-collection-open-with-paused-mini' >>"$progress"
python3 -B "$tools/replay_classic_library_end.py" "$repo" "$site/library"
printf '%s\n' 'measure-unresized-settled-library-anchors' >>"$progress"
python3 -B "$tools/measure_classic_library.py" "$archive" "$IOS_CLASSIC_OUTER_SHA" --player-tools "$tools/replay_classic_player.py"   --android-evidence "$site/library" >"$site/library-anchor-deltas.json"
printf '%s\n' 'actual-settled-library-endpoint-captured-no-motion-claim' >>"$progress"

printf '%s\n' 'real-classic-library-chrome-art-three-cases' >>"$progress"
timeout 140 adb shell am instrument -w -r -e class \
  dev.magictiles.android.library.ClassicLibraryChromeTest \
  dev.magictiles.android.test/androidx.test.runner.AndroidJUnitRunner >"$site/library/classic-chrome-art.txt"
cat "$site/library/classic-chrome-art.txt"
python3 - "$site/library/classic-chrome-art.txt" "$site/library/classic-chrome-art-summary.json" <<'PYART'
import json,re,sys
from pathlib import Path
raw=Path(sys.argv[1]).read_text()
expected={"classicDockBlocksCoveredAlbumWithoutCapturingMiniControl","albumAndFavoritesAreOutlineButDockLibraryStackIsFilled","classicUnderlayRecordsChildPixelsRatherThanOnlyPaintingTheForeground"}
current=None
started,finished={},{}
for line in raw.splitlines():
    if line.startswith("INSTRUMENTATION_STATUS: test="):
        current=line.split("=",1)[1]
    m=re.fullmatch(r"INSTRUMENTATION_STATUS_CODE: (-?\d+)",line)
    if m and current in expected:
        code=int(m[1])
        dst=started if code==1 else finished
        assert current not in dst,(current,code)
        dst[current]=code
assert started=={name:1 for name in expected},started
assert finished=={name:0 for name in expected},finished
assert "OK (3 tests)" in raw and not re.search(r"FAILURES!!!|INSTRUMENTATION_FAILED|Process crashed|AssumptionViolatedException",raw)
Path(sys.argv[2]).write_text(json.dumps({"completedOnActualDevice":True,"passed":sorted(expected),"skipped":0,"failed":0},indent=2)+"\n")
PYART
printf '%s\n' 'art-and-authentic-loaded-library-endpoint-complete' >>"$progress"
