#!/usr/bin/env bash
# Manual-only test fixture wrapper. No release, deploy, publish, or operator test credentials.
set -euo pipefail
kit=$(cd "$(dirname "$0")" && pwd -P)
baseline=e07a2c285e634eeea2bf9cfe3c03776a412dbaa0
ios=$(cd "${1:?pristine iOS 0.45.12 checkout}" && pwd -P)
original=$(cd "$(dirname "${2:?verified original Classic iOS reference ZIP}")" && pwd -P)/$(basename "${2:?verified original Classic iOS reference ZIP}")
out="${3:?fresh output directory}"
[[ "$(uname -m)" == arm64 && ! -e "$out" ]]
[[ "$(git -C "$ios" rev-parse HEAD)" == "$baseline" ]]
git -C "$ios" diff --quiet "$baseline" --
python3 - "$original" "$kit" <<'PY'
import sys
sys.path.insert(0,sys.argv[2])
from pathlib import Path
from verify_loaded_themes import expected_raw_media
expected_raw_media(Path(sys.argv[1]))
PY
export TZ=UTC SIMCTL_CHILD_TZ=UTC
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode_26.6.app/Contents/Developer}"
export DEVELOPER_DIR
[[ -d "$DEVELOPER_DIR" ]]
work=$(mktemp -d)
export RUNNER_TEMP="$work"
udid=
cleanup() {
  if [[ -n "$udid" ]]; then
    xcrun simctl shutdown "$udid" || true
    xcrun simctl delete "$udid" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
xcodebuild -version | tee "$work/xcode.txt"
grep -Fxq 'Xcode 26.6' "$work/xcode.txt"
xcrun simctl list runtimes -j > "$work/installed-runtimes.json"
runtime=$(python3 - "$work/installed-runtimes.json" <<'PY'
import json,sys
found=[r for r in json.load(open(sys.argv[1]))["runtimes"] if r["isAvailable"] and
       r["name"]=="iOS 26.5" and r["version"]=="26.5" and r["buildversion"]=="23F77"]
assert len(found)==1, "The exact previous genuine runtime is required; no Classic or SDK fallback"
print(found[0]["identifier"])
PY
)
copy="$work/staged-ios"
mkdir -p "$copy"
git -C "$ios" archive "$baseline" | tar -xf - -C "$copy"
python3 "$kit/stage_loaded_themes.py" "$copy"
(cd "$copy"; bash Scripts/spectrum-visual-capture.sh build)
app="$work/spectrum-visual/SpectrumVisual.app"
codesign --verify --strict "$app"
udid=$(xcrun simctl create 'Magic Tiles Loaded Theme Pair QA' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
xcrun simctl status_bar "$udid" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
xcrun simctl install "$udid" "$app"
id=com.byterbrod.spectrum.visual
container=$(xcrun simctl get_app_container "$udid" "$id" data)
installed=$(xcrun simctl get_app_container "$udid" "$id" app)
[[ "$container" == *"/Devices/$udid/data/Containers/Data/Application/"* && -x "$installed/SpectrumVisual" ]]
cmp "$app/SpectrumVisual" "$installed/SpectrumVisual"
res="$work/selected-loaded-theme-tests.xcresult"
(
 cd "$copy"
 xcodebuild test -project Tests/ApplePlayerUI/Harness.xcodeproj -scheme ApplePlayerUI \
    -only-testing:ApplePlayerUI/ApplePlayerUITests/testLoadedSpectrumReferencePair \
    -only-testing:ApplePlayerUI/ApplePlayerUITests/testLoadedLiquidReferencePair \
    -configuration Debug -destination "platform=iOS Simulator,id=$udid" \
    -destination-timeout 60 -parallel-testing-enabled NO -test-timeouts-enabled YES \
    -maximum-test-execution-time-allowance 180 -derivedDataPath "$work/ui-derived" -resultBundlePath "$res"
)
xcrun xcresulttool get test-results summary --path "$res" > "$work/summary.json"
xcrun xcresulttool export attachments --path "$res" --output-path "$work/attachments"
python3 "$kit/verify_loaded_themes.py" "$original" "$work/attachments" "$container/Documents" \
  "$work/summary.json" "$installed/SpectrumVisual" "$copy/Tests/SpectrumVisualFixture.swift" \
  "$copy/Tests/ApplePlayerUI/ApplePlayerUITests.swift" "$out"
# Do not leave a publicly routable raw app bundle, certificate, or simulator filesystem.
