"""Install the APK on a disposable *emulator*. Exercise the real launcher UI offline.

Usage: ANDROID_SERIAL=emulator-5554 python3 device_smoke.py app.apk captures [--views-only]
The clean install must not contain prior user data. Never use on a personal device.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import re
import struct
import shutil
import subprocess
import sys
import time
import tempfile
import wave
import xml.etree.ElementTree as ET

PKG = "dev.magictiles.android"
PNG = b"\x89PNG\r\n\x1a\n"


def launcher_component(output: str) -> str:
    pattern = rf"{re.escape(PKG)}/[a-zA-Z0-9_.$]+"
    components = [line.strip() for line in output.splitlines() if re.fullmatch(pattern, line.strip())]
    if len(components) != 1:
        raise AssertionError(f"Unable to resolve the APK's launcher activity: {output}")
    return components[0]


def session_is_playing(sessions: str, title: str) -> bool:
    # Android 15 MediaSessionRecord.dump emits package, state, and metadata at
    # a shared indentation. Never pair another package's PLAYING state or title.
    lines = sessions.splitlines()
    for i, line in enumerate(lines):
        match = re.fullmatch(rf"(\s*)package={re.escape(PKG)}\s*", line)
        if not match:
            continue
        indent = match[1]
        fields = []
        for field in lines[i + 1:]:
            if not field.startswith(indent) or field.lstrip().startswith("package="):
                break
            fields.append(field.strip())
        if (any(re.match(r"state=PlaybackState\s*\{state=(?:PLAYING(?:\(3\))?|3)\b", f) for f in fields)
                and any(f.startswith("metadata: ") and title in f for f in fields)):
            return True
    return False


class DeviceTransportLost(RuntimeError):
    """The disposable emulator stopped responding; not an app assertion."""


def adb_transport_lost(stderr: str) -> bool:
    return re.search(r"device (?:['\"][^'\"]+['\"] )?(?:not found|offline)|no devices/emulators found|connection reset by peer", stderr, re.I) is not None


class Phone:
    def __init__(self, serial: str, dest: Path):
        if not re.fullmatch(r"emulator-\d+", serial):
            raise ValueError("Set ANDROID_SERIAL to a disposable Android emulator")
        adb = shutil.which("adb")
        if not adb:
            sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
            tool = Path(sdk, "platform-tools", "adb") if sdk else None
            if tool is not None and tool.is_file() and os.access(tool, os.X_OK):
                adb = str(tool)
        if not adb:
            raise RuntimeError("Android SDK platform-tools (adb) were not found.")
        self.base = [adb, "-s", serial]
        self.dest = dest
        self.names: list[str] = []
        self.stage = "prepare"
        dest.mkdir(parents=True, exist_ok=True)

    def adb(self, *args, timeout=30, check=True) -> bytes:
        result = subprocess.run(self.base + list(args), capture_output=True, timeout=timeout)
        if check and result.returncode:
            err = result.stderr.decode(errors="replace")
            detail = f"adb {' '.join(args)}: {err} {result.stdout.decode(errors='replace')}"
            if adb_transport_lost(err):
                raise DeviceTransportLost(detail)
            raise RuntimeError(detail)
        return result.stdout

    def shell(self, *args, **kw) -> str:
        return self.adb("shell", *args, **kw).decode(errors="replace").strip()

    def tree(self):
        # ui dump may briefly fail if the view hierarchy is in motion.
        result = self.shell("uiautomator", "dump", "/data/local/tmp/magic-tiles-smoke.xml", timeout=10)
        if "dumped to" not in result.lower():
            raise RuntimeError("UI hierarchy not idle: " + result)
        return ET.fromstring(self.adb("exec-out", "cat", "/data/local/tmp/magic-tiles-smoke.xml"))

    def element(self, *labels, timeout=28, expect=True, packages=None):
        packages = packages or (PKG,)
        end = time.monotonic() + timeout
        last = None
        while time.monotonic() < end:
            try:
                last = self.tree()
            except DeviceTransportLost:
                raise
            except (ET.ParseError, RuntimeError, subprocess.TimeoutExpired):
                time.sleep(0.3)
                continue
            for node in last.iter("node"):
                if node.get("package") not in packages or node.get("enabled") != "true":
                    continue
                names = {part.strip() for field in ("text", "content-desc")
                         for part in node.get(field, "").splitlines()}
                if names.intersection(labels):
                    return node
            time.sleep(0.25)
        if expect:
            if last is not None:
                (self.dest / "last-hierarchy.xml").write_bytes(ET.tostring(last))
            raise AssertionError(f"Missing visible control: {labels}")
        return None

    def _center(self, *labels, **kwargs):
        node = self.element(*labels, **kwargs)
        bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
        if not bounds:
            raise AssertionError(f"No bounds: {labels}")
        l, t, r, b = map(int, bounds.groups())
        if l >= r or t >= b:
            raise AssertionError(f"Empty bounds: {labels}")
        return str((l+r)//2), str((t+b)//2)

    def tap(self, *labels, **kwargs):
        self.shell("input", "tap", *self._center(*labels, **kwargs))
        time.sleep(0.38)

    def mode_hold(self, *labels):
        # Exercise the production 650ms hold with a stationary pointer; a click only changes tab.
        x, y = self._center(*labels)
        self.shell("input", "swipe", x, y, x, y, "760")
        time.sleep(0.55)

    def capture(self, name):
        time.sleep(0.5)
        image = self.adb("exec-out", "screencap", "-p")
        if not image.startswith(PNG) or len(image) < 4000:
            raise AssertionError("Invalid emulator PNG")
        w, h = struct.unpack(">II", image[16:24])
        if min(w, h) < 300:
            raise AssertionError("Screenshot too small")
        (self.dest / f"{name}.png").write_bytes(image)
        self.names.append(name)

    def capture_empty_surfaces(self):
        # Observe these real production states before invoking Android's file picker.
        # This is intentionally separate from post-SAF media playback acceptance.
        self.stage = "empty-player-before-import"
        self.tap("Open player")
        self.element("Import a song first")
        self.capture("03c-player-empty-before-import")
        self.stage = "settings-before-import"
        self.tap("Open settings")
        self.element("Open recap")
        self.capture("03d-settings-empty-before-import")
        for name, theme in (("spectrum", "Spectrum"), ("ios18", "iOS 18"), ("ios26", "iOS 26")):
            self.stage = f"empty-recap-{name}-before-import"
            self.tap(theme)
            self.tap("Open recap")
            self.element("Close recap")
            self.capture(f"04-empty-recap-{name}")
            self.tap("Close recap")
            self.element("Open recap")

    def import_and_play(self):
        self.stage = "create-offline-import-fixture"
        title = "Port Test Recording"
        filename = title + ".wav"
        # Generated click/beep tones, not bundled music or a network source.
        with tempfile.TemporaryDirectory() as tmp:
            sample = Path(tmp) / filename
            rate = 16000
            second = b"".join(struct.pack("<h", int(2200 * math.sin(2*math.pi*220*i/rate)
                                    * (1 if i % 8000 < 2000 else .15))) for i in range(rate))
            with wave.open(str(sample), "wb") as w:
                w.setparams((1, 2, rate, 0, "NONE", "not compressed"))
                w.writeframes(second * 100)
            self.adb("push", str(sample), f"/sdcard/Download/{filename}")
        self.shell("am", "broadcast", "-a", "android.intent.action.MEDIA_SCANNER_SCAN_FILE",
                   "-d", "file:///sdcard/Download/Port%20Test%20Recording.wav")
        self.stage = "native-document-picker"
        self.tap("Import audio")
        docs = ("com.google.android.documentsui", "com.android.documentsui")
        if not self.element(filename, timeout=4, expect=False, packages=docs):
            self.tap("Show roots", "Open navigation drawer", packages=docs)
            self.tap("Downloads", packages=docs)
        self.tap(filename, packages=docs)
        # Multiple-file mode can either return immediately or require an Open action.
        if self.element("OPEN", "Open", timeout=3, expect=False, packages=docs):
            self.tap("OPEN", "Open", packages=docs)
        self.stage = "verify-import-and-playback"
        self.element("Imported: 1", timeout=30)
        self.tap(title)
        end = time.monotonic() + 20
        while time.monotonic() < end:
            sessions = self.shell("dumpsys", "media_session")
            if PKG in sessions and re.search(r"state=PlaybackState\s*\{state=(?:PLAYING(?:\(3\))?|3)\b", sessions):
                return
            time.sleep(.5)
        raise AssertionError("Imported file was tapped, but Android exposes no playing media session")

    def launch(self):
        intent = ("-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER")
        # A launcher enumerates MAIN/LAUNCHER without MATCH_DEFAULT_ONLY and
        # starts the selected component. Implicit am start adds that restriction.
        component = launcher_component(self.shell("cmd", "package", "resolve-activity",
                                                 "--brief", "--query-flags", "0", *intent, "-p", PKG))
        output = self.shell("am", "start", "-W", *intent, "-n", component)
        if "Status: ok" not in output or "Error:" in output:
            raise AssertionError(f"Launcher failed: {output}")

    def run(self, apk: Path, views_only: bool = False):
        if self.shell("getprop", "ro.kernel.qemu") != "1" and self.shell("getprop", "ro.boot.qemu") != "1":
            raise ValueError("Not an emulator")
        if self.shell("pm", "path", PKG, check=False).startswith("package:"):
            raise ValueError("Use a fresh AVD: the test does not delete existing app data")
        for cmd in (("cmd", "connectivity", "airplane-mode", "enable"), ("svc", "wifi", "disable"),
                    ("svc", "data", "disable"), ("input", "keyevent", "KEYCODE_WAKEUP"),
                    ("wm", "dismiss-keyguard")):
            self.shell(*cmd)
        if self.shell("settings", "get", "global", "airplane_mode_on") != "1":
            raise AssertionError("Device is not offline")
        install = self.adb("install", str(apk), timeout=120).decode(errors="replace")
        if "Success" not in install or not self.shell("pm", "path", PKG).startswith("package:"):
            raise AssertionError(f"APK installation was not confirmed: {install}")
        self.adb("logcat", "-c")
        self.stage = "intro"
        self.launch()
        self.element("Skip introduction", "Skip")
        self.capture("01-introduction")
        self.tap("Skip introduction", "Skip")
        self.stage = "game-and-mode-hold"
        self.element("Open play")
        self.capture("02-game")
        self.mode_hold("Open play")
        self.stage = "library-before-import"
        self.tap("Open library")
        self.element("Import audio")
        # Preserve evidence that the actual Library opened even if the native
        # file picker, media decoder, or emulator fails later in this smoke.
        self.capture("03a-library-before-import")
        if views_only:
            self.capture_empty_surfaces()
            self.assert_no_app_crash()
            (self.dest / "empty-visual-evidence.json").write_text(json.dumps({
                "status": "empty-surfaces-observed", "offline": True,
                "apk_sha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
                "device": self.shell("getprop", "ro.product.model"),
                "api": self.shell("getprop", "ro.build.version.sdk"),
                "import_and_playback": "not measured; separate native SAF lane",
                "screens": self.names,
            }, indent=2))
            return
        self.import_and_play()
        self.capture("03-library")
        self.stage = "wave-player-and-settings"
        self.tap("Wave")
        self.element("Discover a new recording")
        self.capture("03b-wave-offline")
        self.tap("Open player")
        self.element("Port Test Recording")
        self.capture("04-player")
        self.tap("Open settings")
        self.element("Open recap")
        self.capture("05-settings")
        self.stage = "recap-all-themes"
        for index, theme in enumerate(("Spectrum", "iOS 18", "iOS 26"), start=1):
            self.tap(theme)
            self.tap("Open recap")
            self.element("Close recap")
            self.capture(f"0{index+5}-recap-{theme.lower().replace(' ', '-')}")
            self.tap("Close recap")
            self.element("Open recap")
        self.stage = "relaunch"
        # Fresh process after onboarding: tab may or may not persist by design.
        self.shell("am", "force-stop", PKG)
        self.launch()
        self.element("Open play", "Open library", "Open player", "Open settings")
        self.capture("09-relaunch")
        self.assert_no_app_crash()
        (self.dest / "smoke.json").write_text(json.dumps({
            "apk_sha256": hashlib.sha256(apk.read_bytes()).hexdigest(),
            "device": self.shell("getprop", "ro.product.model"),
            "api": self.shell("getprop", "ro.build.version.sdk"),
            "locale": self.shell("getprop", "persist.sys.locale") or self.shell("getprop", "ro.product.locale"),
            "offline": True, "imported_and_played": "generated WAV through SAF and Android media session",
            "screens": self.names, "status": "pass"
        }, indent=2))

    def assert_no_app_crash(self):
        crashes = self.adb("logcat", "-b", "crash", "-d").decode(errors="replace")
        if f"Process: {PKG}," in crashes:
            raise AssertionError("App crash; see crash-buffer.txt")


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("apk", type=Path)
    args.add_argument("dest", type=Path)
    args.add_argument("--views-only", action="store_true", help="Capture real empty surfaces; do not claim native SAF or playback")
    inp = args.parse_args()
    dest = inp.dest
    phone = Phone(os.environ.get("ANDROID_SERIAL", ""), dest)
    try:
        phone.run(inp.apk, views_only=inp.views_only)
    except Exception as failure:
        (dest / "smoke-failure.json").write_text(json.dumps({
            "status": "device-transport-lost" if isinstance(failure, DeviceTransportLost) else "failed",
            "last_stage": phone.stage,
            "earlier_screens": phone.names,
            "error": str(failure),
        }, indent=2))
        try:
            phone.capture("FAILURE")
            (dest / "crash-buffer.txt").write_bytes(phone.adb("logcat", "-b", "crash", "-d"))
            if not (dest / "last-hierarchy.xml").exists():
                (dest / "last-hierarchy.xml").write_bytes(ET.tostring(phone.tree()))
        except Exception as diagnostic_error:
            print("Additional diagnostic failed:", diagnostic_error, file=sys.stderr)
        raise
