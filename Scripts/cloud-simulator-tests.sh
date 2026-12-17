#!/usr/bin/env bash
set -euo pipefail
root="$RUNNER_TEMP/cloud-tests"
app="$root/CloudTests.app"
mkdir -p "$app" "$root/objects" "$root/results"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
target="$(uname -m)-apple-ios16.0-simulator"
python3 Tests/CloudHTTPFixture.py "$app" > "$root/results/server.log" 2>&1 &
fixture=$!
trap 'kill "$fixture" 2>/dev/null || true' EXIT
for source in PhononCore/src/*.cpp; do
  xcrun --sdk iphonesimulator clang++ -O2 -std=c++17 -target "$target" -isysroot "$sdk" \
    -I PhononCore/include -c "$source" -o "$root/objects/$(basename "$source" .cpp).o"
done
# Simulator securityd obtains the app's Keychain access group from the Mach-O entitlements.
python3 - "$root/test-entitlements.plist" <<'PY'
import plistlib, sys
app_id = "CLOUDTESTS.com.byterbrod.cloud.tests"
with open(sys.argv[1], "wb") as stream:
    plistlib.dump({"application-identifier": app_id, "keychain-access-groups": [app_id]}, stream)
PY
sources=()
while IFS= read -r source; do
  if [[ "$source" != Native/MagicTiles.swift ]]; then sources+=("$source"); fi
done < Scripts/ios-swift-sources.txt
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -D PHONON_PREVIEW -whole-module-optimization -Onone \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __entitlements -Xlinker "$root/test-entitlements.plist" \
  -module-name MagicTiles -target "$target" -sdk "$sdk" -I PhononCore/include -Xlinker -lc++ \
  "${sources[@]}" Tests/CloudIntegration.swift "$root"/objects/*.o -o "$app/CloudTests"
python3 PhononCore/Models/fetch.py coreml "$root/model"
xcrun coremlcompiler compile "$root/model/nmp.mlpackage" "$root"
cp -R "$root/nmp.mlmodelc" "$app/PhononBasicPitch.mlmodelc"
cp -R Native/Localization/*.lproj "$app/"
bash Scripts/cloud-assets.sh "$app" iphonesimulator
test -s "$app/cloud.json"
python3 - "$app" <<'PY'
import plistlib, pathlib, sys
app = pathlib.Path(sys.argv[1])
info = dict(CFBundleExecutable="CloudTests", CFBundleIdentifier="com.byterbrod.cloud.tests",
            CFBundleName="Cloud Tests", CFBundlePackageType="APPL", CFBundleShortVersionString="1",
            CFBundleVersion="1", CFBundleSupportedPlatforms=["iPhoneSimulator"], MinimumOSVersion="16.0",
            UIDeviceFamily=[1, 2], UILaunchScreen={}, NSAppTransportSecurity={"NSAllowsLocalNetworking":True})
(app / "Info.plist").write_bytes(plistlib.dumps(info))
PY
codesign --force --sign - "$app"
device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(v["udid"] for key,all in sorted(json.load(sys.stdin)["devices"].items(),reverse=True) if ".iOS-" in key for v in all if v.get("isAvailable") and "iPhone" in v["name"]))')
xcrun simctl boot "$device" || xcrun simctl list devices booted | grep -q "$device"
xcrun simctl bootstatus "$device" -b
id=com.byterbrod.cloud.tests
xcrun simctl install "$device" "$app"
container=$(xcrun simctl get_app_container "$device" "$id" data)
for attempt in {1..5}; do
  if xcrun simctl launch "$device" "$id"; then break; fi
  if [[ $attempt == 5 ]]; then
    xcrun simctl spawn "$device" log show --last 2m --style compact --predicate 'eventMessage CONTAINS "com.byterbrod.cloud.tests"' | tail -50 || true
    exit 1
  fi
  sleep 4
done
marker="$container/Documents/result.txt"
for attempt in {1..300}; do
  if [[ -s "$marker" ]] && grep -Eq '^(PASS|FAIL)' "$marker"; then break; fi
  if [[ $((attempt % 20)) == 0 && -s "$marker" ]]; then tail -1 "$marker"; fi
  sleep 1
done
xcrun simctl io "$device" screenshot "$root/results/cloud.png"
if [[ -f "$marker" ]]; then cat "$marker" | tee "$root/results/result.txt"; fi
tail -40 "$root/results/server.log"
grep -q '^PASS' "$marker"
