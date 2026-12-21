#!/usr/bin/env bash
# Execute only on an unused, disposable emulator. Do not clear/overwrite any existing install.
set -euo pipefail
serial=${ANDROID_SERIAL:?Specify disposable emulator serial}
[[ $serial =~ ^emulator-[0-9]+$ ]]
adb=(adb -s "$serial")
main=${1:?debug APK}
test=${2:?matching androidTest APK}
pair=${3:?prepare_weekly_pair.py output directory}
commit=${4:?full Android commit}
[[ $commit =~ ^[0-9a-f]{40}$ ]]
pkg=dev.magictiles.android
qemu=$("${adb[@]}" shell getprop ro.kernel.qemu | tr -d '\r')
[[ "$qemu" == 1 || $("${adb[@]}" shell getprop ro.boot.qemu | tr -d '\r') == 1 ]]
if "${adb[@]}" shell pm path "$pkg" | grep -q '^package:'; then
  echo 'Refusing to overwrite an existing install' >&2
  exit 1
fi
[[ -s "$pair/input/paired-spec.json" && -d "$pair/input/weekly-native-art" ]]
[[ ! -e "$pair/android" ]]
"${adb[@]}" shell wm size 1206x2622
"${adb[@]}" shell wm density 480
"${adb[@]}" shell settings put system font_scale 1.0
"${adb[@]}" shell cmd alarm set-timezone UTC
"${adb[@]}" shell cmd connectivity airplane-mode enable
"${adb[@]}" shell svc wifi disable
"${adb[@]}" shell svc data disable
"${adb[@]}" shell input keyevent KEYCODE_WAKEUP
"${adb[@]}" shell wm dismiss-keyguard
"${adb[@]}" install "$main"
"${adb[@]}" install "$test"
"${adb[@]}" shell run-as "$pkg" mkdir -p files/parity-weekly/input/weekly-native-art
for f in "$pair"/input/*.json "$pair"/input/weekly-native-art/*.jpg "$pair"/input/weekly-native-art/*.json; do
  rel=${f#"$pair/input/"}
  [[ $rel =~ ^[A-Za-z0-9_.\/-]+$ ]]
  "${adb[@]}" shell -T "run-as $pkg sh -c 'cat > files/parity-weekly/input/$rel'" < "$f"
done
"${adb[@]}" shell am instrument -w -r -e pairedWeekly 1 -e pairAndroidCommit "$commit"   -e class dev.magictiles.android.settings.WeeklySettingsCapture   "$pkg.test/androidx.test.runner.AndroidJUnitRunner" | tee "$pair/android-instrumentation.log"
grep -Eq '^OK \(1 test\)' "$pair/android-instrumentation.log"
! grep -Eq 'INSTRUMENTATION_FAILED|FAILURES!!!|Process crashed' "$pair/android-instrumentation.log"
mkdir "$pair/android"
for name in capture.json weekly-spectrum-settings.png weekly-classic-settings.png weekly-liquid-settings.png; do
  "${adb[@]}" exec-out run-as "$pkg" cat "files/parity-weekly/android/$name" > "$pair/android/$name"
  test -s "$pair/android/$name"
done
