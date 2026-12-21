#!/usr/bin/env bash
set -euo pipefail

src="$(cd "${1:?exact source checkout}" && pwd -P)"
tool="$(cd "$(dirname "$0")" && pwd -P)"
inputs="$(cd "${2:?hashed synthetic input corpus}" && pwd -P)"
result="${3:?output directory}"
mkdir -p "$result"
result="$(cd "$result" && pwd -P)"
test "$(git -C "$src" rev-parse HEAD)" = 'e07a2c285e634eeea2bf9cfe3c03776a412dbaa0'
git -C "$src" diff --quiet
work="$(mktemp -d)"
app="$work/VionParity.app"
id="com.byterbrod.cloud.tests"
device=''
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$app" "$work/objects"
exec > >(tee "$result/capture.log") 2>&1
xcodebuild -version
xcrun simctl list runtimes -j > "$result/installed-runtimes.json"
runtime=$(python3 - "$result/installed-runtimes.json" <<'PY'
import json,sys
required=[r for r in json.load(open(sys.argv[1]))["runtimes"] if r["isAvailable"] and
          r["name"].startswith("iOS") and r["version"]=="26.5"]
assert len(required)==1,"Exact iOS runtime missing; refusing substitute"
print(required[0]["identifier"])
PY
)
device=$(xcrun simctl create "MagicTiles synthetic Vion" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
xcrun simctl boot "$device"
# From the pinned Scripts/cloud-simulator-tests.sh: Simulator securityd obtains
# the approved test app's Keychain access group from the Mach-O entitlements.
python3 - "$work/test-entitlements.plist" <<'PYENTITLE'
import plistlib, sys
app_id = "CLOUDTESTS.com.byterbrod.cloud.tests"
with open(sys.argv[1], "wb") as stream:
    plistlib.dump({"application-identifier": app_id, "keychain-access-groups": [app_id]}, stream)
PYENTITLE

(
  cd "$src"
  sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
  target="arm64-apple-ios16.0-simulator"
  for f in PhononCore/src/*.cpp; do
    xcrun --sdk iphonesimulator clang++ -O2 -std=c++17 -target "$target" -isysroot "$sdk" \
      -I PhononCore/include -c "$f" -o "$work/objects/$(basename "$f" .cpp).o"
  done
  sources=()
  while IFS= read -r source; do
    [[ "$source" == "Native/MagicTiles.swift" ]] || sources+=("$source")
  done < Scripts/ios-swift-sources.txt
  xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -Onone -whole-module-optimization \
    -module-name MagicTiles -target "$target" -sdk "$sdk" -I PhononCore/include -Xlinker -lc++ -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$work/test-entitlements.plist" \
    "${sources[@]}" "$tool/VionInteropFixture.swift" "$work"/objects/*.o -o "$app/VionParity"
)
python3 - "$app" "$work" "$id" <<'PY'
import pathlib,plistlib,sys
app,work=map(pathlib.Path,sys.argv[1:3])
bundle=sys.argv[3]
data=dict(CFBundleExecutable="VionParity",CFBundleIdentifier=bundle,CFBundleName="Vion Parity QA",
          CFBundlePackageType="APPL",CFBundleShortVersionString="1",CFBundleVersion="1",
          CFBundleSupportedPlatforms=["iPhoneSimulator"],MinimumOSVersion="16.0",UIDeviceFamily=[1],UILaunchScreen={})
(app/"Info.plist").write_bytes(plistlib.dumps(data))

PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
codesign -d --verbose=2 "$app" 2>&1 | tee "$result/signing-metadata.txt"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
container=$(xcrun simctl get_app_container "$device" "$id" data)
mkdir -p "$container/Documents/inputs"
cp "$inputs/"{inputs.json,polyphonic.wav} "$container/Documents/inputs/"
if [[ -n "${ANDROID_VION_RECEIPTS_DIR:-}" ]]; then
  mkdir -p "$container/Documents/android-input"
  test -s "$ANDROID_VION_RECEIPTS_DIR/android-export.vion"
  cp "$ANDROID_VION_RECEIPTS_DIR/android-export.vion" "$container/Documents/android-input/"
fi
# Same bounded ordinary Simulator launch behavior as the pinned cloud QA.
launched=0
for attempt in {1..5}; do
  if xcrun simctl launch "$device" "$id" 2>&1 | tee -a "$result/launch.log"; then launched=1; break; fi
  if [[ "$attempt" != 5 ]]; then sleep 4; fi
done
if [[ "$launched" != 1 ]]; then
  xcrun simctl list devices -j > "$result/launch-device-state.json" || true
  xcrun simctl spawn "$device" log show --last 3m --style compact     --predicate 'eventMessage CONTAINS "com.byterbrod.cloud.tests" OR ((process == "SpringBoard" OR process == "runningboardd" OR process == "securityd") AND eventMessage CONTAINS "denied")'     > "$result/launch-diagnostics.log" 2>&1 || true
  exit 1
fi
for i in $(seq 1 90); do
  if [[ -s "$container/Documents/chart-error" ]]; then cat "$container/Documents/chart-error" >&2; exit 1; fi
  if [[ -s "$container/Documents/chart-ready" ]]; then break; fi
  sleep 1
done
test -s "$container/Documents/chart-ready"
cp "$container/Documents/output/"{ios-vion-capture.json,ios-export.vion} "$result/"
cp "$inputs/inputs.json" "$result/"
(cd "$result" && shasum -a 256 ios-vion-capture.json ios-export.vion inputs.json > SHA256SUMS)
python3 - "$result/ios-vion-capture.json" "${ANDROID_VION_RECEIPTS_DIR:-}" <<'PY'
import json,sys
x=json.load(open(sys.argv[1]))
assert x["vionExport"]["filename"]=="ios-export.vion"
if sys.argv[2]:
    assert [r["filename"] for r in x["androidImports"]]==["android-export.vion"]
    print("Ordinary iOS importer accepted genuine signed Android fixture, ready for exact tuple comparison.")
else:
    print("No Android interchange payload. Only iOS authoring/import loop measured.")
PY
