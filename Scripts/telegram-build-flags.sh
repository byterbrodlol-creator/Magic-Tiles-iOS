#!/usr/bin/env bash
# Source this file before Swift compilation. Pin the exact TDLib static framework
# and verify the checksum published in the package manifest.
telegram_swift_flags=()
if [[ "${ENABLE_TELEGRAM_MUSIC:-0}" == 1 ]]; then
  root="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/magictiles-tdlib-1.8.71"
  archive="$root/TDLibFramework.zip"
  mkdir -p "$root"
  if [[ ! -s "$archive" ]]; then
    curl --fail --location --retry 3 --output "$archive.part" \
      https://github.com/Swiftgram/TDLibFramework/releases/download/1.8.71-96f502d3/TDLibFramework.zip
    mv "$archive.part" "$archive"
  fi
  printf '%s  %s\n' f5e7e8f6345ede186ceaf7881cc4f06955d3344e819e76f4179a142d2a7eb131 "$archive" | shasum -a 256 -c -
  if [[ ! -d "$root/extracted" ]]; then
    mkdir -p "$root/unpack"
    ditto -x -k "$archive" "$root/unpack"
    mv "$root/unpack" "$root/extracted"
  fi
  framework_dir=$(python3 - "$root/extracted" <<'PY'
import pathlib, plistlib, sys
root = pathlib.Path(sys.argv[1])
for info in root.rglob("Info.plist"):
    if info.parent.suffix != ".xcframework":
        continue
    for lib in plistlib.loads(info.read_bytes())["AvailableLibraries"]:
        if lib["SupportedPlatform"] == "ios" and not lib.get("SupportedPlatformVariant") and "arm64" in lib["SupportedArchitectures"]:
            framework = info.parent / lib["LibraryIdentifier"] / lib["LibraryPath"]
            if framework.name == "TDLibFramework.framework":
                print(framework.parent)
                raise SystemExit(0)
raise SystemExit("iOS arm64 TDLib framework not found")
PY
)
  test -n "$framework_dir"
  telegram_swift_flags=(-F "$framework_dir" -framework TDLibFramework -lz)
fi
