#!/usr/bin/env python3
"""Check that the Android-only WebRTC callback doesn't fork the iOS file protocol."""
from pathlib import Path
import sys

repo = Path(__file__).resolve().parents[2]
original = (repo / "Native/MultiplayerRTC.html").read_bytes()
android = (repo / "android/app/src/main/assets/match-rtc.html").read_bytes()
ios_callback = b"webkit.messageHandlers.multiplayer.postMessage({peer, kind, value})"
android_callback = b"MagicRtc.emit(peer, kind, value)"
if original.count(ios_callback) != 1 or android.count(android_callback) != 1:
    sys.exit("Expected exactly one platform bridge callback per client.")
if original.replace(ios_callback, android_callback) != android:
    sys.exit("The bundled Android WebRTC transport diverged from the reviewed iOS transport.")
print("The bundled WebRTC file protocol matches iOS; only the native callback differs.")
