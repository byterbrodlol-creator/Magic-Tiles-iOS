#!/usr/bin/env bash
# Exact-source native iOS Simulator chart/VION fixture. Never signs a distribution build.
set -euo pipefail
tool=$(cd "$(dirname "$0")"&&pwd -P)
src=$(cd "${1:?clean iOS 0.45.12 checkout}"&&pwd -P)
inputs=$(cd "${2:?prepared immutable chart inputs}"&&pwd -P)
result=${3:?output directory}
baseline=e07a2c285e634eeea2bf9cfe3c03776a412dbaa0
[[ "$(git -C "$src" rev-parse HEAD)" == "$baseline" ]]
git -C "$src" diff --quiet "$baseline" --
[[ $(uname -m) == arm64 ]]
export DEVELOPER_DIR="${IOS_DEVELOPER_DIR:-/Applications/Xcode_26.6.app/Contents/Developer}"
export TZ=UTC SIMCTL_CHILD_TZ=UTC
runtime_version="${IOS_RUNTIME_VERSION:-26.5}"
mkdir -p "$result"
result=$(cd "$result"&&pwd -P)
work=$(mktemp -d)
app="$work/ChartParity.app"
id="com.byterbrod.chartparity"
mkdir -p "$app" "$work/basic" "$work/objects"
udid=
cleanup() {
  if [[ -n "$udid" ]]; then
    xcrun simctl shutdown "$udid" || true
    xcrun simctl delete "$udid" || true
  fi
}
trap cleanup EXIT
xcodebuild -version | tee "$result/xcode.txt"
xcrun simctl list runtimes -j > "$result/installed-runtimes.json"
runtime=$(python3 - "$result/installed-runtimes.json" "$runtime_version" <<'PY'
import json,sys
required=[r for r in json.load(open(sys.argv[1]))["runtimes"] if r["isAvailable"] and
          r["name"].startswith("iOS") and r["version"]==sys.argv[2]]
assert len(required)==1,"Exact iOS runtime missing; refusing substitute"
print(required[0]["identifier"])
PY
)
udid=$(xcrun simctl create "MagicTiles synthetic charts" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
(
  cd "$src"
  python3 PhononCore/Models/fetch.py coreml "$work/basic"
  xcrun coremlcompiler compile "$work/basic/nmp.mlpackage" "$work/basic"
  cp -R "$work/basic/nmp.mlmodelc" "$app/PhononBasicPitch.mlmodelc"
  if [[ -n "${IOS_PINNED_DEMUCS_DIR:-}" ]]; then
    model="$(cd "$IOS_PINNED_DEMUCS_DIR" && pwd -P)"
    # Use only already validated release model + originally published manifest.
    test -s "$model/compiled-sha256.txt"
    (cd "$model" && shasum -a 256 -c compiled-sha256.txt)
    cp -R "$model/PhononDemucs.mlmodelc" "$app/PhononDemucs.mlmodelc"
  fi
  sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
  target="arm64-apple-ios16.0-simulator"
  for f in PhononCore/src/*.cpp; do
    xcrun --sdk iphonesimulator clang++ -O3 -std=c++17 -target "$target" -isysroot "$sdk"       -I PhononCore/include -c "$f" -o "$work/objects/$(basename "$f" .cpp).o"
  done
  sources=()
  while IFS= read -r source; do
    [[ "$source" == "Native/MagicTiles.swift" ]] || sources+=("$source")
  done < Scripts/ios-swift-sources.txt
  echo "Typecheck the isolated chart runner against the actual pinned Swift source"
  xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -typecheck -whole-module-optimization -D PHONON_PREVIEW -module-name MagicTiles -target "$target" -sdk "$sdk" -I PhononCore/include "${sources[@]}" "$tool/NativeChartFixture.swift"
  xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -O -D PHONON_PREVIEW     -module-name MagicTiles -target "$target" -sdk "$sdk" -I PhononCore/include -Xlinker -lc++     "${sources[@]}" "$tool/NativeChartFixture.swift" "$work"/objects/*.o -o "$app/ChartParity"
  bash Scripts/cloud-assets.sh "$app" iphonesimulator
  cp -R Native/Localization/*.lproj "$app/"
)
python3 - "$app" "$work" "$id" <<'PY'
import pathlib,plistlib,sys
app,work=map(pathlib.Path,sys.argv[1:3])
bundle=sys.argv[3]
data=dict(CFBundleExecutable="ChartParity",CFBundleIdentifier=bundle,CFBundleName="Chart Parity QA",
          CFBundlePackageType="APPL",CFBundleShortVersionString="1",CFBundleVersion="1",
          CFBundleSupportedPlatforms=["iPhoneSimulator"],MinimumOSVersion="16.0",UIDeviceFamily=[1,2],UILaunchScreen={})
(app/"Info.plist").write_bytes(plistlib.dumps(data))
(work/"fixture-entitlements.xcent").write_bytes(plistlib.dumps({
    "application-identifier":"QA00000000."+bundle,
    "keychain-access-groups":["QA00000000."+bundle],
    "get-task-allow":True,
}))
PY
codesign --force --sign - --entitlements "$work/fixture-entitlements.xcent" "$app"
xcrun simctl install "$udid" "$app"
container=$(xcrun simctl get_app_container "$udid" "$id" data)
mkdir -p "$container/Documents/inputs"
cp -R "$inputs/." "$container/Documents/inputs/"
if [[ -n "${ANDROID_VION_RECEIPTS_DIR:-}" ]]; then
  mkdir -p "$container/Documents/android-input"
  for name in "$ANDROID_VION_RECEIPTS_DIR"/*.vion; do
    test -s "$name"
    cp "$name" "$container/Documents/android-input/"
  done
fi
xcrun simctl launch "$udid" "$id"
for i in $(seq 1 800); do
  if [[ -s "$container/Documents/chart-error" ]]; then
    cat "$container/Documents/chart-error" >&2
    exit 1
  fi
  if [[ -s "$container/Documents/chart-ready" ]]; then break; fi
  sleep 1
done
test -s "$container/Documents/chart-ready"
cp "$container/Documents/output/"{ios-chart-capture.json,ios-export.vion} "$result/"
cp "$inputs/inputs.json" "$result/"
(cd "$result" && shasum -a 256 ios-chart-capture.json ios-export.vion inputs.json > SHA256SUMS)
python3 - "$result/ios-chart-capture.json" <<'PY'
from collections import Counter
import json,sys
x=json.load(open(sys.argv[1]))
cases=Counter((r["engine"],r["ingress"]) for r in x["cases"])
assert cases["Classic","f32-core"]==cases["Adaptive","f32-core"]==20
assert cases["Classic","wav-file"]==cases["Adaptive","wav-file"]==24
assert cases["Phonon DSP","wav-file"]==cases["Phonon 2","wav-file"]==24
assert x["vionExport"]["filename"]=="ios-export.vion"
print(len(x["cases"]),"actual iOS chart outputs",cases)
for row in x["unavailable"]:print("UNVERIFIED:",row)
PY
