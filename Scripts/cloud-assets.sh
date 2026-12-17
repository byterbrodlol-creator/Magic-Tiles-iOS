#!/usr/bin/env bash
set -euo pipefail
app=$1
platform=${2:-iphoneos}
catalog="$RUNNER_TEMP/CloudMusic.xcassets"
ditto Native/Assets.xcassets "$catalog"
if [[ "${MT_ONEDRIVE_BRANDING_LICENSED:-0}" == 1 ]]; then
  output="$catalog/Cloud/CloudOneDrive.imageset"
  mkdir -p "$output"
  curl -fsSL --retry 3 https://res.cdn.office.net/files/fabric-cdn-prod_20230815.002/assets/brand-icons/product/svg/onedrive_48x1.svg -o "$output/cloud.svg"
  printf '%s  %s\n' 393fe3509c33de52e4dcfb7aece1a5ea41d8114ac1be0d68b13948cc28962f6a "$output/cloud.svg" | shasum -a 256 -c -
  printf '%s\n' '{"images":[{"filename":"cloud.svg","idiom":"universal"}],"info":{"author":"xcode","version":1},"properties":{"preserves-vector-representation":true,"template-rendering-intent":"original"}}' > "$output/Contents.json"
fi
xcrun actool "$catalog" --compile "$app" --platform "$platform" --minimum-deployment-target 16.0 \
  --target-device iphone --target-device ipad --warnings --errors
test -s "$app/Assets.car"
