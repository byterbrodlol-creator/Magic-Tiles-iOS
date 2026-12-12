"""Verify both IPA editions come from the same version and build."""
import plistlib
import sys
import zipfile

def info(path):
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None, path
        return plistlib.loads(archive.read("Payload/MagicTiles.app/Info.plist"))

standard, spotify = map(info, sys.argv[1:])
for key in ("CFBundleVersion", "CFBundleShortVersionString"):
    assert standard[key] == spotify[key], key
assert standard["CFBundleIdentifier"] == "com.byterbrod.magictiles"
assert spotify["CFBundleIdentifier"] == "com.byterbrod.magictiles.spotifyedition"
assert "SpotifyLibraryApproved" not in standard
assert "CFBundleURLTypes" not in standard
assert spotify["SpotifyLibraryApproved"] is False
assert "audio" in standard["UIBackgroundModes"]
assert "audio" in spotify["UIBackgroundModes"]
print("IPA editions verified")
