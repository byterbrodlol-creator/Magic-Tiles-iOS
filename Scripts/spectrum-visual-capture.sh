#!/usr/bin/env bash
set -euo pipefail

root="$RUNNER_TEMP/spectrum-visual"
app="$root/SpectrumVisual.app"
suite="${1:-all}"
id=com.byterbrod.spectrum.visual
mkdir -p "$root/captures"
if [[ "$suite" == build || "$suite" == all ]]; then
mkdir -p "$app" "$root/objects"
swiftc -swift-version 5 -parse-as-library Native/Weekly/Spectrum{History,Statistics,Backup,Week,Listener}.swift Tests/SpectrumStatisticsTests.swift -o "$root/statistics-tests"
"$root/statistics-tests"
swiftc -parse-as-library Native/Weekly/WeeklyDaysMath.swift Tests/WeeklyChartsTests.swift -o "$root/chart-tests"
"$root/chart-tests"
swiftc -parse-as-library Native/Weekly/WeeklyStoriesTiming.swift Tests/WeeklyStoriesTimingTests.swift -o "$root/story-tests"
"$root/story-tests"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
target="$(uname -m)-apple-ios16.0-simulator"
for source in PhononCore/src/*.cpp; do
  xcrun --sdk iphonesimulator clang++ -O2 -std=c++17 -target "$target" -isysroot "$sdk" -I PhononCore/include -c "$source" -o "$root/objects/$(basename "$source" .cpp).o"
done
sources=()
while IFS= read -r source; do
  if [[ "$source" != Native/MagicTiles.swift ]]; then sources+=("$source"); fi
done < Scripts/ios-swift-sources.txt
xcrun --sdk iphonesimulator swiftc -swift-version 5 -D SPECTRUM_VISUAL_CAPTURE -parse-as-library -Onone -module-name MagicTiles -target "$target" -sdk "$sdk" -I PhononCore/include -Xlinker -lc++ "${sources[@]}" Tests/SpectrumVisualFixture.swift Tests/WeeklyVisualFixture.swift Tests/MotionArtworkVideoTests.swift "$root"/objects/*.o -o "$app/SpectrumVisual"
bash Scripts/cloud-assets.sh "$app" iphonesimulator
cp -R Native/Localization/*.lproj "$app/"
cp Native/ArtistITunesBadge.png Tests/WeeklyFixture.txt "$app/"
python3 - "$app" <<'PY'
import math, pathlib, plistlib, struct, sys, wave
app = pathlib.Path(sys.argv[1])
data = dict(CFBundleExecutable='SpectrumVisual', CFBundleIdentifier='com.byterbrod.spectrum.visual',
            CFBundleName='Spectrum Visual QA', CFBundlePackageType='APPL', CFBundleShortVersionString='1',
            CFBundleVersion='1', CFBundleSupportedPlatforms=['iPhoneSimulator'], MinimumOSVersion='16.0',
            UIDeviceFamily=[1,2], UILaunchScreen={})
(app/'Info.plist').write_bytes(plistlib.dumps(data))
# One longer recording for the Wave ranker, which excludes clips under 30s.
for track, seconds in enumerate([15, 15, 15, 32]):
    with wave.open(str(app/f'fixture-{track}.wav'),'wb') as output:
        rate = 22050
        output.setparams((1,2,rate,0,'NONE','not compressed'))
        samples = []
        for index in range(rate*seconds):
            t = index / rate
            beat = (t * (1.7 + track*.13)) % 1
            level = (0.15 + 0.7 * math.sin(t*.5)**2) * math.exp(-beat*4)
            wave_value = math.sin(2*math.pi*(220+track*65)*t)
            samples.append(round(25000*level*wave_value))
        output.writeframes(struct.pack('<'+'h'*len(samples), *samples))
PY
codesign --force --sign - "$app"
if [[ "$suite" == build ]]; then
  tar -C "$root" -czf "$RUNNER_TEMP/simulator-fixture.tar.gz" SpectrumVisual.app
  exit 0
fi
else
  tar -C "$root" -xzf "$RUNNER_TEMP/simulator-fixture.tar.gz"
fi

if [[ "$suite" == additional ]]; then
  bash Scripts/weekly-capture.sh "" "$id" "$root" additional 2>&1 | tee "$root/captures/weekly-devices.log"
  exit 0
fi
device=$(xcrun simctl list devices booted available -j | python3 -c 'import json,sys;d=json.load(sys.stdin); print(next((v["udid"] for key, all in d["devices"].items() if ".iOS-" in key for v in all if v.get("isAvailable") and "iPhone" in v["name"]), ""))')
if [[ -z "$device" ]]; then
  device=$(xcrun simctl list devices available -j | python3 -c 'import json,sys;d=json.load(sys.stdin); print(next(v["udid"] for key, all in sorted(d["devices"].items(), reverse=True) if ".iOS-" in key for v in all if v.get("isAvailable") and "iPhone" in v["name"]))')
  xcrun simctl boot "$device"
fi
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
xcrun simctl install "$device" "$app"
if [[ "$suite" == iphone || "$suite" == all ]]; then
  bash Scripts/weekly-capture.sh "$device" "$id" "$root" primary 2>&1 | tee "$root/captures/weekly-primary.log"
  if [[ "$suite" == iphone ]]; then exit 0; fi
fi
container=$(xcrun simctl get_app_container "$device" "$id" data)
marker="$container/Documents/spectrum-visual-state.txt"
mkdir -p "$(dirname "$marker")"
wave_marker="$container/Documents/wave-visual-state.txt"
wave_rail_marker="$container/Documents/wave-rail-verified"
library_playlist_marker="$container/Documents/library-playlist-verified"
artist_album_marker="$container/Documents/artist-album-verified"
for mode in motion-cover smart-playback telegram-spectrum telegram-classic telegram-liquid online-spectrum online-classic online-liquid classic library-classic settings-classic liquid library-liquid throttled-liquid settings-liquid settings-hold-liquid artist-liquid wave-search-liquid artist-album-empty vinyl spectrum rail queue library library-playlist settings prism-all prism-one crosslight optical-border motion lyrics-words lyrics-lines wave-energy wave-dark wave-rail wave-loading wave-opening wave-empty wave-search wave-rail-empty; do
  xcrun simctl terminate "$device" "$id" 2>/dev/null || true
  rm -f "$marker" "$wave_marker" "$wave_rail_marker" "$library_playlist_marker" "$artist_album_marker"
  state="$marker"
  if [[ "$mode" == online-* ]]; then
    state="$container/Documents/online-visual-state.txt"
    rm -f "$state"
  fi
  if [[ "$mode" == wave-* ]]; then state="$wave_marker"; fi
  if [[ "$mode" == wave-rail ]]; then state="$wave_rail_marker"; fi
  if [[ "$mode" == library-playlist ]]; then state="$library_playlist_marker"; fi
  if [[ "$mode" == artist-album-empty ]]; then state="$artist_album_marker"; fi
  recorder=""
  if [[ "$mode" == library-liquid || "$mode" == throttled-liquid || "$mode" == online-* || "$mode" == motion || "$mode" == wave-opening || "$mode" == wave-empty ]]; then
    xcrun simctl io "$device" recordVideo --codec=h264 "$root/captures/$mode.mp4" &
    recorder=$!
    sleep 1
  fi
  appearance="Spectrum"
  case "$mode" in
    *classic) appearance="Apple Music Classic" ;;
    *liquid) appearance="Apple Music Liquid Glass" ;;
  esac
  scenario="$mode"
  if [[ "$mode" == throttled-liquid ]]; then scenario=library-liquid; fi
  launch=$(SIMCTL_CHILD_SPECTRUM_QA_CASE="$scenario" xcrun simctl launch "$device" "$id" -MT.offlinePlayer.appearance "$appearance")
  echo "$launch"
  if [[ "$mode" == throttled-liquid || "$mode" == online-* ]]; then
    # Run at ~50% duty cycle. Limit only the just-launched
    # simulator fixture. Leave the compositor and the recording process alone.
    python3 - "${launch##*: }" "$state" <<'PY'
import os, pathlib, signal, subprocess, sys, time
pid, marker = int(sys.argv[1]), pathlib.Path(sys.argv[2])
def fixture():
    return pid > 1 and pathlib.Path(subprocess.check_output(
        ["ps", "-p", str(pid), "-o", "comm="], text=True).strip()).name == "SpectrumVisual"
if not fixture():
    raise SystemExit("Expected the simulator fixture process")
start = time.monotonic()
idle = 0.0
try:
    while not marker.exists() and time.monotonic() - start < 45:
        before = time.monotonic()
        os.kill(pid, signal.SIGSTOP)
        time.sleep(0.005)
        os.kill(pid, signal.SIGCONT)
        idle += time.monotonic() - before
        time.sleep(0.005)
finally:
    if fixture():
        os.kill(pid, signal.SIGCONT)
elapsed = time.monotonic() - start
print(f"Fixture duty cycle {1 - idle/elapsed:.1%} over {elapsed:.2f} seconds")
PY
  fi
  for attempt in {1..60}; do
    [[ ! -s "$state" ]] || break
    sleep 1
  done
  if [[ -s "$state" ]]; then tee "$root/captures/$mode.txt" < "$state"; fi
  if [[ "$mode" == motion-cover ]]; then
    grep -Fxq 'mode=motion-cover passed preview=passed silent=passed save=passed restore=passed delete=passed' "$state"
    continue
  fi
  if [[ "$mode" == smart-playback ]]; then
    grep -Fq 'mode=smart-playback passed' "$state"
    continue
  fi
  # State marker precedes the final SwiftUI transaction. Wait for its animation.
  sleep 1
  xcrun simctl io "$device" screenshot "$root/captures/$mode.png"
  if [[ "$mode" == wave-empty ]]; then sleep 2; fi
  if [[ -n "$recorder" ]]; then
    kill -INT "$recorder"
    wait "$recorder" || true
    test -s "$root/captures/$mode.mp4"
  fi
  test -s "$root/captures/$mode.png"
  test -s "$state"
  if [[ "$mode" == telegram-* ]]; then
    grep -Fxq "mode=$mode skin=$appearance rows=4 covers=3" "$state"
    continue
  fi
  if [[ "$mode" == online-* ]]; then
    grep -Fq "mode=$mode skin=$appearance stable=passed" "$state"
    continue
  fi
  if [[ "$scenario" == library-classic || "$scenario" == library-liquid ]]; then
    grep -Fq 'miniTransport=passed' "$state"
  fi
  if [[ "$mode" == wave-* ]]; then
    grep -Fq "mode=$mode" "$wave_marker"
    if [[ "$mode" == wave-rail ]]; then grep -Eq 'expanded=true peaks=[1-9][0-9]*' "$wave_rail_marker"; fi
    if [[ "$mode" == wave-loading ]]; then grep -Fq 'ready=2 fraction=0.375' "$state"; fi
    if [[ "$mode" == wave-empty || "$mode" == wave-rail-empty ]]; then grep -Fq 'ready=0 current=false search=false' "$wave_marker"; fi
    if [[ "$mode" == wave-search ]]; then grep -Fq 'ready=0 current=false search=true' "$wave_marker"; fi
    continue
  fi
  if [[ "$mode" == artist-album-empty ]]; then
    grep -Fq "get-all visible tracks=0" "$state"
    continue
  fi
  if [[ "$mode" == library-playlist ]]; then
    grep -Fq "library-playlist visible" "$state"
    continue
  fi
  grep -Eq 'peaks=[1-9][0-9]*' "$marker"
  if [[ "$mode" == rail ]]; then
    grep -Fq 'wave=false' "$marker"
  else
    grep -Fq 'wave=true' "$marker"
  fi
  case "$mode" in
    prism-all) grep -Fq 'repeat=1 shuffle=false' "$marker" ;;
    prism-one) grep -Fq 'repeat=2 shuffle=false' "$marker" ;;
    lyrics-words) grep -Fq 'lyrics=true lyricLine=0 explicitWords=2' "$marker" ;;
    lyrics-lines) grep -Fq 'lyrics=true lyricLine=1 explicitWords=0' "$marker" ;;
    crosslight) grep -Fq 'repeat=0 shuffle=true' "$marker" ;;
    optical-border) grep -Fq 'repeat=2 shuffle=true' "$marker" ;;
  esac
  if [[ "$mode" == queue ]]; then grep -Fq 'queue=true' "$marker"; fi
done

# Catch both an ignored appearance selection and a missing mini-to-full transition.
for pair in 'telegram-spectrum telegram-classic' 'telegram-classic telegram-liquid' 'classic liquid' 'classic library-classic' 'liquid library-liquid' 'library-classic library-liquid'; do
  read -r first second <<< "$pair"
  if cmp -s "$root/captures/$first.png" "$root/captures/$second.png"; then
    echo "Unexpected identical screenshots for $first and $second" >&2
    exit 1
  fi
done
python3 Tests/SpectrumCaptureChecks.py "$root/captures"


# Driver taps/presses are deliberately separate from the scripted capture path.
# Reuse this exact installed fixture/device, never a clone without the fixture.
xcrun simctl terminate "$device" "$id" 2>/dev/null || true
xcodebuild test -project Tests/ApplePlayerUI/Harness.xcodeproj -scheme ApplePlayerUI \
  -configuration Debug -destination "platform=iOS Simulator,id=$device" \
  -destination-timeout 60 -parallel-testing-enabled NO -test-timeouts-enabled YES \
  -maximum-test-execution-time-allowance 120 -derivedDataPath "$root/ui-derived" \
  -resultBundlePath "$root/captures/apple-player-interactions.xcresult"

if [[ "$suite" == all ]]; then
  bash Scripts/weekly-capture.sh "$device" "$id" "$root" additional 2>&1 | tee "$root/captures/weekly-devices.log"
fi
