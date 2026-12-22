#!/usr/bin/env bash
set -euo pipefail
tool="$(cd "$(dirname "$0")" && pwd -P)"
ios="$(cd "${1:?require pristine pinned Apple source}" && pwd -P)"
inputs="$(cd "${2:?require hash-checked synthetic chart inputs}" && pwd -P)"
result="${3:?require output folder}"
mkdir -p "$result"
result="$(cd "$result" && pwd -P)"
[[ "$(git -C "$ios" rev-parse HEAD)" == e07a2c285e634eeea2bf9cfe3c03776a412dbaa0 ]]
git -C "$ios" diff --quiet
work="$(mktemp -d)"
app="$work/PhononOrthogonal.app"
device=""
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl shutdown "$device" || true; xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$app" "$work/objects"
python3 "$tool/insert_orthogonal_phonon_tap.py" "$ios" "$work/staged"
cp "$work/staged/ios-orthogonal-source-receipt.json" "$result/"
cp "$inputs/inputs.json" "$result/"
xcodebuild -version | tee "$result/xcode.txt"
xcrun simctl list runtimes -j > "$result/runtimes.json"
runtime="$(python3 - "$result/runtimes.json" <<'PY'
import json,sys
x=[x for x in json.load(open(sys.argv[1]))['runtimes'] if x.get('isAvailable') and x['name']=='iOS 26.5' and x['version']=='26.5' and x['buildversion']=='23F77']
assert len(x)==1,'Refuse a non-identical iOS Simulator runtime'
print(x[0]['identifier'])
PY
)"
device="$(xcrun simctl create "MagicTiles synthetic Phonon ingress" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")"
xcrun simctl boot "$device"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
target="arm64-apple-ios16.0-simulator"
(
 cd "$ios"
 for file in PhononCore/src/*.cpp; do
   xcrun --sdk iphonesimulator clang++ -O3 -std=c++17 -target "$target" -isysroot "$sdk" \
      -I PhononCore/include -c "$file" -o "$work/objects/$(basename "$file" .cpp).o"
 done
 # Same narrow Swift component set as pinned iOS native Phonon tests.
 xcrun --sdk iphonesimulator swiftc -O -swift-version 5 -parse-as-library \
    -D PHONON_PREVIEW -D MAGIC_QA_ORTHOGONAL_PHONON_TAP -target "$target" -sdk "$sdk" -I PhononCore/include -Xlinker -lc++ \
    Native/{PhononData,MusicAnalysis,TileRules,ChartDiagnostics,ProgressModels}.swift \
    "$work/staged/PhononAudio.swift" "$tool/NativeOrthogonalIngressFixture.swift" "$work"/objects/*.o -o "$app/PhononOrthogonal"
)
python3 - "$app" <<'PY'
import pathlib,plistlib,sys
p=pathlib.Path(sys.argv[1])
p.joinpath('Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='PhononOrthogonal',
    CFBundleIdentifier='com.byterbrod.phonon.orthogonal.reference',CFBundlePackageType='APPL',
    CFBundleShortVersionString='1',CFBundleVersion='1',CFBundleSupportedPlatforms=['iPhoneSimulator'],
    MinimumOSVersion='16.0',UIDeviceFamily=[1,2],UILaunchScreen={})))
PY
codesign --force --sign - "$app"
codesign --verify --strict "$app"
xcrun simctl bootstatus "$device" -b
id=com.byterbrod.phonon.orthogonal.reference
xcrun simctl install "$device" "$app"
container="$(xcrun simctl get_app_container "$device" "$id" data)"
mkdir -p "$container/Documents/inputs"
cp "$inputs"/{inputs.json,stereo_44100_train.wav,stereo_44100_holdout.wav,stereo_22050_channels.wav} "$container/Documents/inputs/"
xcrun simctl launch "$device" "$id" 2>&1 | tee "$result/launch.log"
save_progress() {
  local checkpoint="$container/Documents/ingress-progress"
  if [[ -s "$checkpoint" ]]; then
    cp "$checkpoint" "$result/"
    cat "$result/ingress-progress" >&2
  fi
}
for i in {1..120}; do
  if [[ -s "$container/Documents/ingress-error" ]]; then
    save_progress
    cp "$container/Documents/ingress-error" "$result/"
    cat "$result/ingress-error" >&2
    exit 1
  fi
  if [[ -s "$container/Documents/ingress-ready" ]]; then break; fi
  sleep 1
done
if [[ ! -s "$container/Documents/ingress-ready" ]]; then
  save_progress
  echo "Timed out waiting for final native ingress receipt" >&2
  exit 1
fi
cp "$container/Documents/output/"{ios-orthogonal-ingress.json,*.f32le} "$result/"
(cd "$result" && shasum -a 256 ios-orthogonal-source-receipt.json ios-orthogonal-ingress.json inputs.json *.f32le > SHA256SUMS)
