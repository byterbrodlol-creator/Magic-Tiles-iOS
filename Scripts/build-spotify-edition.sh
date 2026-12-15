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
source Scripts/telegram-build-flags.sh
swift_sources=()
while IFS= read -r source; do swift_sources+=("$source"); done < Scripts/ios-swift-sources.txt
xcrun --sdk iphoneos swiftc -swift-version 5 -D PHONON_PREVIEW -D SPOTIFY_EDITION -parse-as-library -O -module-name MagicTiles -target arm64-apple-ios16.0 -sdk "$SDK" -I PhononCore/include -Xlinker -lc++ "${telegram_swift_flags[@]}" "${swift_sources[@]}" "$RUNNER_TEMP"/phonon-ios/*.o -o "$app/MagicTiles"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.byterbrod.magictiles.spotifyedition' "$plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Magic Tiles Spotify' "$plist"
/usr/libexec/PlistBuddy -c 'Add :SpotifyLibraryApproved bool false' "$plist"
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
