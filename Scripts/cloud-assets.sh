#!/usr/bin/env bash
set -euo pipefail
app=$1
platform=${2:-iphoneos}
catalog="Native/Assets.xcassets"
xcrun actool "$catalog" --compile "$app" --platform "$platform" --minimum-deployment-target 16.0 \
  --target-device iphone --target-device ipad --warnings --errors
test -s "$app/Assets.car"
