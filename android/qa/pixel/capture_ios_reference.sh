#!/usr/bin/env bash
# Read-only-source iOS 0.45.12 Weekly reference capture on a disposable macOS runner.
set -euo pipefail
tools_dir=$(cd "$(dirname "$0")" && pwd -P)
baseline=e07a2c285e634eeea2bf9cfe3c03776a412dbaa0
repo=$(cd "${1:?iOS checkout at $baseline required}" && pwd -P)
out=${2:?Empty/additive output directory required}
runtime_version=${IOS_RUNTIME_VERSION:-26.5}
xcode_dir=${IOS_DEVELOPER_DIR:-/Applications/Xcode_26.6.app/Contents/Developer}
[[ -d "$xcode_dir" ]]
[[ "$(git -C "$repo" rev-parse HEAD)" == "$baseline" ]]
git -C "$repo" diff --quiet "$baseline" --
[[ $(uname -m) == arm64 ]]
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
export DEVELOPER_DIR="$xcode_dir"
export TZ=UTC SIMCTL_CHILD_TZ=UTC
screen=1206x2622
work=$(mktemp -d)
export RUNNER_TEMP="$work"
udid=
cleanup() {
  if [[ -n "$udid" ]]; then
    xcrun simctl shutdown "$udid" || true
    xcrun simctl delete "$udid" || true
  fi
}
trap cleanup EXIT
xcodebuild -version | tee "$out/xcode.txt"
xcrun simctl list runtimes -j > "$out/installed-runtimes.json"
identifier=$(python3 - "$out/installed-runtimes.json" "$runtime_version" <<'PY'
import json, sys
r = [x for x in json.load(open(sys.argv[1]))["runtimes"]
     if x["isAvailable"] and x["name"].startswith("iOS") and x["version"] == sys.argv[2]]
if len(r) != 1:
    raise SystemExit("Pin an exact available iOS runtime; do not silently downgrade")
print(r[0]["identifier"])
PY
)
udid=$(xcrun simctl create "MagicTiles paired QA" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$identifier")
xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b
xcrun simctl status_bar "$udid" override --time '9:41' --dataNetwork wifi --wifiMode active --batteryLevel 100 --batteryState discharging
(
  source_copy="$repo"
  if [[ "${IOS_EXPORT_NATIVE_ART:-0}" == 1 || "${IOS_EXPORT_PLAYER_ASSETS:-0}" == 1 ]]; then
    source_copy="$work/pristine-ios"
    mkdir -p "$source_copy"
    git -C "$repo" archive "$baseline" | tar -xf - -C "$source_copy"
    if [[ "${IOS_EXPORT_NATIVE_ART:-0}" == 1 ]]; then
      python3 "$tools_dir/add_weekly_art_export.py" "$source_copy/Tests/WeeklyVisualFixture.swift"
    fi
    if [[ "${IOS_EXPORT_PLAYER_ASSETS:-0}" == 1 ]]; then
      python3 "$tools_dir/add_player_asset_export.py" "$source_copy/Tests/SpectrumVisualFixture.swift"
    fi
  fi
  cd "$source_copy"
  bash Scripts/spectrum-visual-capture.sh build
  root="$RUNNER_TEMP/spectrum-visual"
  xcrun simctl install "$udid" "$root/SpectrumVisual.app"
  bash Scripts/weekly-capture.sh "$udid" com.byterbrod.spectrum.visual "$root" primary
  cp -R "$root/captures/weekly" "$out/"
  if [[ "${IOS_EXPORT_NATIVE_ART:-0}" == 1 ]]; then
    container=$(xcrun simctl get_app_container "$udid" com.byterbrod.spectrum.visual data)
    cp -R "$container/Documents/weekly-native-art" "$out/"
    cp "$container/Documents/weekly-layout-metrics.json" "$out/"
    python3 - "$out/weekly-native-art" "$repo/Tests/WeeklyFixture.txt" <<'PYART'
import hashlib, json, pathlib, sys
target = pathlib.Path(sys.argv[1])
seeds = {50}
for mode in pathlib.Path(sys.argv[2]).read_text().splitlines():
    p = mode.split("|")
    if p[0] in ("track", "album", "artist"):
        seeds.add(int(p[2]))
files = {}
for seed in sorted(seeds):
    path = target / f"weekly-art-{seed}.jpg"
    payload = path.read_bytes()
    assert payload.startswith(b"\xff\xd8") and payload.endswith(b"\xff\xd9"), path
    files[path.name] = hashlib.sha256(payload).hexdigest()
(target / "art-digests.json").write_text(json.dumps(files, indent=2)+"\n")
PYART
  fi
  if [[ "${IOS_EXPORT_PLAYER_ASSETS:-0}" == 1 ]]; then
    container=$(xcrun simctl get_app_container "$udid" com.byterbrod.spectrum.visual data)
    SIMCTL_CHILD_SPECTRUM_QA_CASE=library-classic SIMCTL_CHILD_SPECTRUM_QA_EXPORT_ASSETS=1 \
      xcrun simctl launch --terminate-running-process "$udid" com.byterbrod.spectrum.visual \
      -MT.offlinePlayer.appearance "Apple Music Classic"
    for i in $(seq 1 90); do
      [[ -s "$container/Documents/spectrum-native-assets/library-manifest.json" ]] && break
      sleep 1
    done
    test -s "$container/Documents/spectrum-native-assets/library-manifest.json"
    cp -R "$container/Documents/spectrum-native-assets" "$out/"
    python3 - "$out/spectrum-native-assets" <<'PYASSET'
import hashlib, json, pathlib, sys
target = pathlib.Path(sys.argv[1])
raw=json.loads((target/"library-manifest.json").read_text())
assert len(raw)==3 and {row["index"] for row in raw}=={0,1,2}
files={}
for row in raw:
    for key in ("audio","renderedJPEG","libraryCover"):
        path=target/row[key]
        body=path.read_bytes()
        assert body
        files[path.name]=hashlib.sha256(body).hexdigest()
(target/"library-asset-digests.json").write_text(json.dumps(files,indent=2)+"\n")
PYASSET
  fi
)
python3 - "$out" "$screen" "$baseline" "$identifier" <<'PY'
from pathlib import Path
import hashlib, json, struct, sys
out = Path(sys.argv[1])
width, height = map(int, sys.argv[2].split("x"))
state = out/"weekly"/"iphone"
images = sorted(state.glob("*/*.png"))
assert len(images) == 81, len(images)
rows = []
for image in images:
    body = image.read_bytes()
    assert body.startswith(b"\x89PNG\r\n\x1a\n"), image
    assert struct.unpack_from(">II", body, 16) == (width, height), image
    rows.append({"png": str(image.relative_to(out)), "sha256": hashlib.sha256(body).hexdigest(),
                 "name": str(image.relative_to(state).with_suffix(""))})
(out/"reference-inventory.json").write_text(json.dumps({
    "platform": "ios", "commit": sys.argv[3], "device": "iPhone 17 Pro",
    "runtime": sys.argv[4], "locale": "ru", "viewport": [width,height],
    "frames": rows,
    "scope": "Native iOS WeeklyVisualFixture endpoints, not Android pairs or motion."
}, indent=2)+"\n")
print(f"Verified {len(rows)} native iOS Weekly endpoint PNGs of {width}x{height}")
PY
