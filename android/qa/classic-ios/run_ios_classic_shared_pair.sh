#!/usr/bin/env bash
# Build the already established native visual fixture exactly once on a disposable device.
set -euo pipefail
rootdir=$(cd "$(dirname "$0")" && pwd -P)
baseline=e07a2c285e634eeea2bf9cfe3c03776a412dbaa0
ios=$(cd "${1:?pristine iOS 0.45.12 checkout}" && pwd -P)
out=${2:?fresh output directory}
[[ ! -e "$out" && "$(uname -m)" == arm64 ]]
[[ "$(git -C "$ios" rev-parse HEAD)" == "$baseline" ]]
git -C "$ios" diff --quiet "$baseline" --
export TZ=UTC SIMCTL_CHILD_TZ=UTC
DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode_26.6.app/Contents/Developer}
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
found=[r for r in json.load(open(sys.argv[1]))['runtimes'] if r['isAvailable'] and r['name']=='iOS 26.5' and r['version']=='26.5' and r['buildversion']=='23F77']
assert len(found)==1, 'Expected exactly the previous genuine macOS runner iOS 26.5 (23F77), no fallback'
print(found[0]['identifier'])
PY
)
udid=$(xcrun simctl create 'Magic Tiles Classic Pair QA' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
xcrun simctl boot "$udid"
copy="$work/staged-ios"
mkdir -p "$copy"
git -C "$ios" archive "$baseline" | tar -xf - -C "$copy"
python3 "$rootdir/add_player_asset_export.py" "$copy/Tests/SpectrumVisualFixture.swift"
python3 "$rootdir/add_classic_window_probe.py" "$copy/Tests/SpectrumVisualFixture.swift"
patched_sha=$(shasum -a 256 "$copy/Tests/SpectrumVisualFixture.swift" | cut -d' ' -f1)
(
  cd "$copy"
  bash Scripts/spectrum-visual-capture.sh build
)
app="$RUNNER_TEMP/spectrum-visual/SpectrumVisual.app"
codesign --verify --strict "$app"
xcrun simctl bootstatus "$udid" -b
xcrun simctl install "$udid" "$app"
bash "$rootdir/capture_ios_classic_pair.sh" "$ios" "$udid" "$out"
test -s "$out/classic-window.json"
cp "$work/installed-runtimes.json" "$out/"
python3 - "$out" "$baseline" "$runtime" "$patched_sha" <<'PY'
import hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1])
files={f.name:hashlib.sha256(f.read_bytes()).hexdigest() for f in sorted(root.iterdir()) if f.is_file()}
assert {'library-classic.png','classic.png','same-build-library-classic-assets.zip','native-classic-evidence.json','classic-window.json'}<=files.keys()
assert files['library-classic.png'] != files['classic.png']
file_receipt={'schema':'magic-classic-native-shared-export/v1','apple_reference':sys.argv[2],
   'runtime_identifier':sys.argv[3],'runtime_version':'26.5','runtime_build':'23F77','device':'iPhone 17 Pro',
   'fixture_source_test_tapped_sha256':sys.argv[4],'files':files,
   'scope':'Two settled native iOS 0.45.12 fixture endpoints and exact same-build synthetic WAV/LRC/JPEG bytes; no motion/visual comparison, playback parity or Android claim.'}
(root/'native-classic-shared-export.json').write_text(json.dumps(file_receipt,indent=2)+'\n')
PY
