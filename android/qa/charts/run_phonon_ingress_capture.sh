#!/usr/bin/env bash
set -euo pipefail
app="${1:?debug APK}"; tests="${2:?matching androidTest APK}"; inputs="${3:?exact offline corpus}"; native="${4:?checked native PCM and metadata}"; out="${5:?evidence folder}"
pkg=dev.magictiles.android
finder="$pkg.test/androidx.test.runner.AndroidJUnitRunner"
: "${ANDROID_SERIAL:?use only a dedicated emulator}"
[[ "$ANDROID_SERIAL" =~ ^emulator-[0-9]+$ ]]
adb shell 'test "$(getprop ro.kernel.qemu)" = 1 || test "$(getprop ro.boot.qemu)" = 1'
if adb shell pm path "$pkg" | grep -q '^package:'; then echo 'Refuse to overwrite any installed app' >&2; exit 1; fi
# sys.boot_completed can precede the phone service. Do not start the app
# while any offline fence is still unavailable on this disposable AVD.
ready=0
for _ in {1..35}; do
  if timeout 8 adb shell service check phone 2>/dev/null | tr -d '\r' | grep -Fxq 'Service phone: found' &&
     timeout 8 adb shell cmd connectivity airplane-mode enable &&
     timeout 8 adb shell svc wifi disable && timeout 8 adb shell svc data disable &&
     [[ "$(timeout 8 adb shell settings get global airplane_mode_on 2>/dev/null | tr -d '\r')" == 1 ]]; then
    ready=1; break
  fi
  sleep 2
done
if [[ "$ready" != 1 ]]; then
  echo 'Disposable Android framework or verified offline state did not become ready; APK not installed.' >&2
  exit 1
fi
echo 'Fresh Android phone service and offline settings verified before installing the test APK.'
adb install "$app"
adb install "$tests"

adb shell "run-as $pkg mkdir -p files/NativePhononIngress/output"
cmp "$inputs/inputs.json" "$native/inputs.json"
files=(inputs.json polyphonic.wav polyphonic_stereo_44k.wav)
for name in "${files[@]}"; do
  adb shell -T "run-as $pkg sh -c 'cat >files/NativePhononIngress/$name'" <"$inputs/$name"
done
for name in ios-phonon-ingress.json polyphonic.native-mono.f32le polyphonic_stereo_44k.native-mono.f32le; do
  adb shell -T "run-as $pkg sh -c 'cat >files/NativePhononIngress/$name'" <"$native/$name"
done
mkdir -p "$out"
sha256sum "$app" "$tests" > "$out/installed-sha256.txt"
adb shell am instrument -w -r -e class "${pkg}.game.NativePhononIngressCapture" -e magic.phononIngress 1 "$finder" | tee "$out/instrumentation.txt"
grep -Eq '^OK \(1 test\)' "$out/instrumentation.txt"
test "$(grep -c '^INSTRUMENTATION_STATUS_CODE: 0' "$out/instrumentation.txt")" == 1
! grep -Eq 'INSTRUMENTATION_FAILED|FAILURES!!!|Process crashed' "$out/instrumentation.txt"
for name in android-phonon-ingress.json polyphonic.android-mono.f32le polyphonic_stereo_44k.android-mono.f32le; do
  adb exec-out run-as "$pkg" cat "files/NativePhononIngress/output/$name" > "$out/$name"
  test -s "$out/$name"
done
