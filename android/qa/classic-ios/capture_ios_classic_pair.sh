#!/usr/bin/env bash
# Extra test-only capture on an already provisioned disposable Mac fixture. No build, install or publish.
set -euo pipefail
repo=${1:?pinned iOS checkout}; udid=${2:?disposable test simulator UUID}; out=${3:?new output directory}
baseline=e07a2c285e634eeea2bf9cfe3c03776a412dbaa0
id=com.byterbrod.spectrum.visual
[[ $(git -C "$repo" rev-parse HEAD) == "$baseline" ]]
[[ $udid =~ ^[0-9A-Fa-f-]{36}$ && ! -e $out ]]
container=$(xcrun simctl get_app_container "$udid" "$id" data)
installed=$(xcrun simctl get_app_container "$udid" "$id" app)
[[ $container == *"/Devices/$udid/data/Containers/Data/Application/"* && -x "$installed/SpectrumVisual" ]]
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export TZ=UTC SIMCTL_CHILD_TZ=UTC
xcrun simctl status_bar "$udid" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
xcodebuild -version > "$out/xcode.txt"
xcrun simctl list devices booted -j | python3 -c '
import json,sys
r=[k for k, ds in json.load(sys.stdin)["devices"].items() for d in ds
   if d["udid"]==sys.argv[1] and d["state"]=="Booted"]
assert len(r)==1 and ".iOS-" in r[0], "Expected one matching booted iOS simulator"
print(r[0])' "$udid" > "$out/runtime.txt"

for scenario in library-classic classic; do
  docs="$container/Documents"
  state="$docs/spectrum-visual-state.txt"
  assets="$docs/spectrum-native-assets"
  window="$docs/classic-window.json"
  xcrun simctl terminate "$udid" "$id" 2>/dev/null || true
  [[ ! -e "$state" ]] || mv "$state" "$tmp/prior-$scenario.txt"
  [[ ! -e "$assets" ]] || mv "$assets" "$tmp/prior-assets-$scenario"
  [[ ! -e "$window" ]] || mv "$window" "$tmp/prior-window-$scenario.json"
  SIMCTL_CHILD_SPECTRUM_QA_CASE="$scenario" SIMCTL_CHILD_SPECTRUM_QA_EXPORT_ASSETS=1 \
    xcrun simctl launch "$udid" "$id" -MT.offlinePlayer.appearance 'Apple Music Classic' \
    -AppleLanguages '(en)' -AppleLocale en_US -MT.volume 1
  for n in {1..90}; do
    [[ ! -s "$state" || ! -s "$assets/library-manifest.json" ]] || break
    sleep 1
  done
  grep -Eq "^mode=$scenario .* duration=15\.0 repeat=0 shuffle=false" "$state"
  if [[ $scenario == library-classic ]]; then grep -Fq 'miniTransport=passed' "$state"; fi
  cp -R "$assets" "$tmp/$scenario"
  cp "$state" "$out/$scenario.state.txt"
  sleep 1
  # Reuse the same launch/state marker for the matching Library endpoint.
  xcrun simctl io "$udid" screenshot "$out/$scenario.png"
  if [[ $scenario == classic && -s "$window" ]]; then cp "$window" "$out/classic-window.json"; fi
done
# Verify real visible native clock and captions on the original screenshot; do not infer them from the filename.
cat > "$tmp/read-classic.swift" <<'SWIFT'
import Foundation
import Vision
let handler = VNImageRequestHandler(url: URL(fileURLWithPath: CommandLine.arguments[1]), options: [:])
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["en-US"]
request.usesLanguageCorrection = false
try handler.perform([request])
for observation in request.results ?? [] {
    if let text = observation.topCandidates(1).first?.string { print(text) }
}
SWIFT
xcrun swift "$tmp/read-classic.swift" "$out/classic.png" > "$out/classic-ocr.txt"
python3 - "$tmp" "$out" "$baseline" "$udid" "$installed/SpectrumVisual" <<'PY'
import hashlib,json,pathlib,re,struct,sys,zipfile
work,out=map(pathlib.Path,sys.argv[1:3]); baseline,udid=sys.argv[3:5]
sha=lambda data:hashlib.sha256(data).hexdigest()
raw=(out/'classic.png').read_bytes(); library_raw=(out/'library-classic.png').read_bytes()
assert raw!=library_raw, "Library and full player are not distinct visual states"
for frame in (raw,library_raw):
    assert frame[:8]==b'\x89PNG\r\n\x1a\n' and struct.unpack_from('>II',frame,16)==(1206,2622)
ocr=(out/'classic-ocr.txt').read_bytes(); text=ocr.decode().replace(' ','').replace('−','-').replace('–','-')
assert all(s in text for s in ('012','SpectrumQA','0:00','0:15')), 'Native screenshot does not prove matched UI clock'
expected={'baseline':baseline,'appearance':'Apple Music Classic','scenario':'library-classic'}
manifest_file='library-manifest.json'
a,b=work/'library-classic',work/'classic'
rows=json.loads((a/manifest_file).read_bytes()); other=json.loads((b/manifest_file).read_bytes())
assert rows==other and [r['index'] for r in rows]==[2,1,0]
selected=rows[-1]
assert selected['title']=='012 / A very long bilingual title · Длинное название с мягкой прокруткой' and selected['seconds']==15
assert sha(selected['lyrics'].encode())=='a8749d7460878f44b5a98379369ec060f41b1ce1cfc0c21324a223b437b2be1f'
data={}
for row in rows:
    for key in ('audio','renderedJPEG','libraryCover'):
        name=row[key]; assert re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9._-]{1,79}',name) and name not in data
        assert (a/name).is_file() and (b/name).is_file() and not (a/name).is_symlink() and not (b/name).is_symlink()
        first=(a/name).read_bytes(); assert first==(b/name).read_bytes()
        data[name]=first
hashes={key:sha(value) for key,value in data.items()}
assets=out/'same-build-library-classic-assets.zip'
with zipfile.ZipFile(assets,'w',zipfile.ZIP_DEFLATED) as z:
    for n,v in data.items():z.writestr(n,v)
    z.writestr(manifest_file,json.dumps(rows,ensure_ascii=False))
    z.writestr('library-asset-digests.json',json.dumps(hashes))
    z.writestr('library-export-provenance.json',json.dumps(expected))
window=out/'classic-window.json'
window_state=json.loads(window.read_bytes()) if window.exists() else None
if window_state is not None:
    assert window_state['width']==402 and window_state['height']==874 and window_state['scale']==3
    assert window_state['top']>0 and window_state['bottom']>0
report={ 'schema':1,'baseline':baseline,'device':udid,'runtime':(out/'runtime.txt').read_text().strip(),
         'binary_sha256':sha(pathlib.Path(sys.argv[5]).read_bytes()),'locale':'en-US','viewport':[1206,2622],
         'scale':3,'appearance':'Apple Music Classic','scene':'classic','selected':selected['title'],'artist':selected['artist'],
         'duration_seconds':15,'fixture_volume':1.0,'expected_elapsed_seconds':0,
         'expected_transport':'paused by pinned classic launch, no resume scenario',
         'ios_insets':window_state or 'No native window probe in this prebuilt fixture; exclude system bands and do not claim matched insets.',
         'ios_window_sha256':sha(window.read_bytes()) if window.exists() else None,
         'source_markers':{c:sha((out/f'{c}.state.txt').read_bytes()) for c in ('classic','library-classic')},
         'png_sha256':sha(raw),'library_png_sha256':sha(library_raw),'native_ocr_sha256':sha(ocr),'original_native_media_sha256':hashes,
         'library_assets_zip_sha256':sha(assets.read_bytes()),'selected_track_library_cover':selected['libraryCover'] }
(out/'native-classic-evidence.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
PY
