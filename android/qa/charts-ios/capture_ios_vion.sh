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
id="com.byterbrod.chartparity.vion"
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
    -module-name MagicTiles -target "$target" -sdk "$sdk" -I PhononCore/include -Xlinker -lc++ \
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
(work/"fixture-entitlements.xcent").write_bytes(plistlib.dumps({
    "application-identifier":"QA00000000."+bundle,
    "keychain-access-groups":["QA00000000."+bundle],
    "get-task-allow":True,
}))
PY
codesign --force --sign - --entitlements "$work/fixture-entitlements.xcent" "$app"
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
xcrun simctl launch "$device" "$id"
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
