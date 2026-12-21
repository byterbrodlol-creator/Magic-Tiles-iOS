#!/usr/bin/env bash
set -euo pipefail
tool="$(cd "$(dirname "$0")" && pwd -P)"
ios="$(cd "${1:?require pristine pinned Apple source}" && pwd -P)"
result="${2:?require output folder}"
mkdir -p "$result"
result="$(cd "$result" && pwd -P)"
[[ "$(git -C "$ios" rev-parse HEAD)" == e07a2c285e634eeea2bf9cfe3c03776a412dbaa0 ]]
git -C "$ios" diff --quiet "$ios/Tests/WeeklyVisualFixture.swift" "$ios/Tests/WeeklyFixture.txt"
work="$(mktemp -d)"
app="$work/WeeklyArtOnly.app"
device=""
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$app"
python3 "$tool/extract_weekly_art_body.py" "$ios/Tests/WeeklyVisualFixture.swift" "$ios/Tests/WeeklyFixture.txt" "$work/staged"
cp "$work/staged/art-source-provenance.json" "$result/"
xcodebuild -version | tee "$result/xcode.txt"
xcrun simctl list runtimes -j > "$result/runtimes.json"
runtime="$(python3 - "$result/runtimes.json" <<'PY'
import json,sys
x=[x for x in json.load(open(sys.argv[1]))['runtimes'] if x.get('isAvailable') and x['name']=='iOS 26.5' and x['version']=='26.5' and x['buildversion']=='23F77']
assert len(x)==1,'Refuse a non-identical OSX Simulator runtime'
print(x[0]['identifier'])
PY
)"
device="$(xcrun simctl create "MagicTiles fixture JPEG only" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")"
xcrun simctl boot "$device"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -Onone -swift-version 5 -parse-as-library -target arm64-apple-ios16.0-simulator -sdk "$sdk" \
  "$work/staged/LiteralPinnedWeeklyArtwork.swift" "$tool/WeeklyArtOnlyFixture.swift" -o "$app/WeeklyArtOnly"
python3 - "$app" <<'PY'
import pathlib,plistlib,sys
p=pathlib.Path(sys.argv[1])
p.joinpath('Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='WeeklyArtOnly',
    CFBundleIdentifier='com.byterbrod.weekly.art.reference',CFBundlePackageType='APPL',
    CFBundleShortVersionString='1',CFBundleVersion='1',CFBundleSupportedPlatforms=['iPhoneSimulator'],
    MinimumOSVersion='16.0',UIDeviceFamily=[1,2],UILaunchScreen={})))
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
id=com.byterbrod.weekly.art.reference
xcrun simctl install "$device" "$app"
container="$(xcrun simctl get_app_container "$device" "$id" data)"
SIMCTL_CHILD_TZ=UTC xcrun simctl launch "$device" "$id" -AppleLanguages '(ru)' -AppleLocale 'ru_RU'
for i in {1..120}; do
  if [[ -s "$container/Documents/weekly-native-art-error" ]]; then cat "$container/Documents/weekly-native-art-error" >&2; exit 1; fi
  if [[ -s "$container/Documents/weekly-native-art-ready" ]]; then break; fi
  sleep 1
done
test -s "$container/Documents/weekly-native-art-ready"
cp -R "$container/Documents/weekly-native-art" "$result/"
cp "$container/Documents/weekly-layout-metrics.json" "$result/"
(cd "$result" && shasum -a 256 art-source-provenance.json weekly-layout-metrics.json weekly-native-art/*.jpg weekly-native-art/art-digests.json > SHA256SUMS)
