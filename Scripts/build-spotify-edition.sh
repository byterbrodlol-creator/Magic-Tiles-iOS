#!/usr/bin/env bash
# Run after standard packaging; reuse model assets and C++ objects.
set -euo pipefail
app=Payload/MagicTiles.app
plist="$app/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
standard="Magic-Tiles-$version.ipa"
spotify="Magic-Tiles-Spotify-$version.ipa"
test -s "$standard"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
swift_sources=()
while IFS= read -r source; do swift_sources+=("$source"); done < Scripts/ios-swift-sources.txt
native_flags=()
native_sources=()
native_link=()
if [[ "${SPOTIFY_NATIVE_TEST:-0}" == 1 ]]; then
  probe_root=Experiments/SpotifyNative
  archive=$(find "$RUNNER_TEMP/spotify-native" -type f -name libspectrum_native_probe.a)
  test -n "$archive"
  test -f "$archive"
  native_flags=(-D SPOTIFY_NATIVE_TEST -I "$probe_root/include")
  native_sources=("$probe_root/NativeProbe.swift" Native/SpotifyNativeTestView.swift)
  native_link=("$archive" -framework AudioToolbox -framework CoreAudio -framework AVFoundation -framework Security -framework CoreFoundation -framework SystemConfiguration -framework Foundation -framework CFNetwork -liconv -lresolv -lz)
fi
xcrun --sdk iphoneos swiftc -swift-version 5 -D PHONON_PREVIEW -D SPOTIFY_EDITION "${native_flags[@]}" -parse-as-library -O -module-name MagicTiles -target arm64-apple-ios16.0 -sdk "$SDK" -I PhononCore/include -Xlinker -lc++ "${swift_sources[@]}" "${native_sources[@]}" "$RUNNER_TEMP"/phonon-ios/*.o "${native_link[@]}" -o "$app/MagicTiles"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.byterbrod.magictiles.spotifyedition' "$plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Magic Tiles Spotify' "$plist"
/usr/libexec/PlistBuddy -c 'Add :SpotifyLibraryApproved bool false' "$plist"
if [[ "${SPOTIFY_NATIVE_TEST:-0}" == 1 ]]; then
  /usr/libexec/PlistBuddy -c 'Add :SpotifyNativeTest bool true' "$plist"
  cp Experiments/SpotifyNative/UPSTREAM-LICENSE.txt "$app/SpotifyNative-LICENSE.txt"
fi
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes array' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0 dict' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0:CFBundleURLName string com.byterbrod.magictiles.spotify' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0:CFBundleURLSchemes array' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string com.byterbrod.magictiles.spotify' "$plist"
plutil -lint "$plist"
rm -f "$spotify"
zip -qry "$spotify" Payload
unzip -t "$spotify"
python3 Scripts/check-ios-localization.py --ipa "$spotify"
python3 Scripts/check-ipa-editions.py "$standard" "$spotify"
