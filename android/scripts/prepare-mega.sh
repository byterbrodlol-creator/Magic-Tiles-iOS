#!/usr/bin/env bash
# Build the same official MEGA SDK revision as the iOS distribution. No registration keys or user sessions required.
set -euo pipefail
app=$(cd "$(dirname "$0")/.." && pwd)
: "${ANDROID_HOME:?Android SDK is required}" "${NDK_ROOT:?Android NDK r27b+ is required}" "${JAVA_HOME:?JDK 17 is required}"
for cmd in swig curl tar patch autoconf automake libtoolize unzip; do command -v "$cmd" >/dev/null; done
sdk_sha=1c13b13cb90c77f61e38d228b73a4a6fa8df67ca
scratch=$(mktemp -d "${TMPDIR:-/tmp}/magic-mega.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
curl --proto '=https' --tlsv1.2 -fsSL "https://codeload.github.com/meganz/sdk/tar.gz/$sdk_sha" -o "$scratch/sdk.tgz"
printf '%s  %s\n' 60d37c2e38a7907d16bfc20d978838c6a27391b2735ebc2d1fba1cf5d9a1b778 "$scratch/sdk.tgz" | sha256sum -c -
mkdir "$scratch/src";tar -xzf "$scratch/sdk.tgz" -C "$scratch/src" --strip-components=1
sdk="$scratch/src";jni="$sdk/examples/android/ExampleApp/app/src/main/jni"
# Upstream's historically HTTP URL no longer redirects reliably. Use the same hash-checked release over HTTPS.
sed -i 's|http://curl.haxx.se/download/|https://curl.se/download/|;s|firebase/firebase-android-sdk/master/|firebase/firebase-android-sdk/8f02834e94f8b24a7cf0f777562cad73c6b9a40f/|' "$jni/build.sh"
export BUILD_ARCHS="${BUILD_ARCHS:-arm64-v8a x86_64}"
(cd "$jni" && bash build.sh all)
stage="$scratch/publish";mkdir -p "$stage/java/nz/mega/sdk" "$stage/java/dev/magictiles/android/sources" "$stage/assets/licenses" "$stage/jniLibs"
cp -R "$jni/../java/nz/mega/sdk/." "$stage/java/nz/mega/sdk/"
cp -R "$sdk/bindings/java/nz/mega/sdk/." "$stage/java/nz/mega/sdk/"
rm -f "$stage/java/nz/mega/sdk/MegaApiSwing.java"
cp "$app/optional/mega/OfficialMegaGateway.kt" "$stage/java/dev/magictiles/android/sources/"
cp -R "$jni/../jniLibs/." "$stage/jniLibs/"
cp "$app/../Scripts/CloudMega/MEGA-LICENSE.txt" "$stage/assets/licenses/MEGA.txt"
for abi in $BUILD_ARCHS; do test -s "$stage/jniLibs/$abi/libmega.so"; done
# Don't mix old bindings with new native ABIs.
test ! -e "$app/.mega-sdk" || { echo 'Move the previous .mega-sdk out of the way and retry' >&2; exit 1; }
mv "$stage" "$app/.mega-sdk"
