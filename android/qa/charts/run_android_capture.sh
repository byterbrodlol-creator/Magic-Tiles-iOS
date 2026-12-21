#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 4 ]]; then
  echo "Usage: $0 signed-debug.apk androidTest.apk digested-input-dir output-dir" >&2
  echo "Use a dedicated emulator. Input directory may include the signed ios-export.vion from the pinned iOS fixture." >&2
  exit 2
fi
app="$1"; tests="$2"; inputs="$3"; out="$4"
pkg=dev.magictiles.android
finder="$pkg.test/androidx.test.runner.AndroidJUnitRunner"
if ! command -v adb >/dev/null && [[ -x "${ANDROID_HOME:-}/platform-tools/adb" ]]; then
  export PATH="$ANDROID_HOME/platform-tools:$PATH"
fi
command -v adb >/dev/null
adb shell 'test "$(getprop ro.kernel.qemu)" = 1 || test "$(getprop ro.boot.qemu)" = 1' || { echo 'Dedicated emulator required for fixture isolation' >&2; exit 2; }
if adb shell pm path "$pkg" | grep -q '^package:'; then
  echo 'Use a fresh emulator: existing app data is not overwritten.' >&2
  exit 2
fi
adb shell cmd connectivity airplane-mode enable
adb shell svc wifi disable
adb shell svc data disable
adb install "$app"
adb install "$tests"
adb shell "run-as $pkg mkdir -p files/NativeChartFixtures"
for f in "$inputs"/inputs.json "$inputs"/*.wav "$inputs"/*.f32; do
  name="$(basename "$f")"
  [[ "$name" =~ ^[A-Za-z0-9_.-]+$ && -f "$f" ]]
  adb shell -T "run-as $pkg sh -c 'cat >files/NativeChartFixtures/$name'" <"$f"
done
if [[ -f "$inputs/ios-export.vion" ]]; then
  adb shell -T "run-as $pkg sh -c 'cat >files/NativeChartFixtures/ios-export.vion'" <"$inputs/ios-export.vion"
else
  adb shell "run-as $pkg rm -f files/NativeChartFixtures/ios-export.vion"
fi
adb shell "run-as $pkg rm -f files/NativeChartFixtures/output/android-chart-capture.json files/NativeChartFixtures/output/android-export.vion"
mkdir -p "$out"
adb shell am instrument -w -e class "${pkg}.game.NativeChartParityCapture" -e magic.chartCapture 1 "$finder" | tee "$out/instrumentation.txt"
grep -q 'OK (2 tests)' "$out/instrumentation.txt"
adb exec-out run-as "$pkg" cat files/NativeChartFixtures/output/android-chart-capture.json > "$out/android-chart-capture.json"
python3 -m json.tool "$out/android-chart-capture.json" >/dev/null
adb exec-out run-as "$pkg" cat files/NativeChartFixtures/output/android-export.vion > "$out/android-export.vion"
test -s "$out/android-export.vion"
python3 - "$out" "$inputs" <<'PY_RECEIPT'
import hashlib
import json
from pathlib import Path
import sys

out, inputs = map(Path, sys.argv[1:])
report = json.loads((out / 'android-chart-capture.json').read_text())

def check(field, artifact):
    with artifact.open('rb') as stream:
        sha = hashlib.file_digest(stream, 'sha256').hexdigest()
    r = report.get(field, {})
    if r.get('artifactFileSha256') != sha or r.get('filename') != artifact.name:
        raise SystemExit(f'Android could not attest to the exact bytes for {field}')

check('vionExport', out / 'android-export.vion')
source = inputs / 'ios-export.vion'
if source.is_file():
    check('iosImport', source)
PY_RECEIPT
