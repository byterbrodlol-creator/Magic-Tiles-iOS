#!/usr/bin/env bash
# Sourced by the native packaging job. Skip the SDK if the app has no registration.
# Bash 3.2 treats expansion of an empty array as unbound under set -u.
mega_swift_flags=(-D CLOUD_MUSIC)
if [[ -n "${MT_MEGA_APP_KEY:-}" || "${CHECK_MEGA_SDK:-0}" == 1 ]]; then
  derived="$RUNNER_TEMP/CloudMega"
  (cd Scripts/CloudMega && xcodebuild -scheme CloudMega -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO build)
  products="$derived/Build/Products/Release-iphoneos"
  framework=$(find "$products" -name CloudMega.framework -type d -print -quit)
  test -s "$framework/CloudMega"
  mkdir -p Payload/MagicTiles.app/Frameworks
  ditto "$framework" Payload/MagicTiles.app/Frameworks/CloudMega.framework
  cp Scripts/CloudMega/MEGA-LICENSE.txt Payload/MagicTiles.app/
  mega_swift_flags=(-I Scripts/CloudMega/Sources/CloudMega/include -F "$(dirname "$framework")" -framework CloudMega -Xlinker -rpath -Xlinker @executable_path/Frameworks)
fi
