#!/usr/bin/env python3
"""Offline Android QA driver for an original, pinned iOS Library/Artist media PAIRED INPUT.

This produces real endpoint screenshots and trace evidence, not a pixel-match or animation certificate.
Only a fresh, disposable Android 15 emulator is supported; existing installs are never overwritten.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import stat
import struct
import subprocess
import time
from urllib.parse import unquote, urlsplit
import wave
import zipfile
import xml.etree.ElementTree as ET

BASELINE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
PKG = "dev.magictiles.android"
RUNNER = f"{PKG}.test/androidx.test.runner.AndroidJUnitRunner"
TEST = f"{PKG}.library.NativeLibraryPairSeedTest#seedExactIosLibraryArtworkAndPausedQueue"
SIZE = (1206, 2622)
DENSITY = 480
MAX_ZIP = 64 * 1024 * 1024
TITLES = ("012 / A very long bilingual title · Длинное название с мягкой прокруткой", "Second cover – violet", "Third cover – cyan")
CASES = {"library": ("Spectrum", 0), "library-classic": ("Apple Music Classic", 0),
         "library-liquid": ("Apple Music Liquid Glass", 1), "artist-liquid": ("Apple Music Liquid Glass", 0)}
LRC_SHORT = "a8749d7460878f44b5a98379369ec060f41b1ce1cfc0c21324a223b437b2be1f"
LRC_LIQUID = "9f7bcda0095a2075d80e22bd51c739591404feb397e153e3b654b6601c6ead56"
PNG = b"\x89PNG\r\n\x1a\n"


def require(condition, details):
    if not condition:
        raise ValueError(details)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def file_sha(path: Path) -> str:
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def checked_sha(path: Path, expected: str) -> str:
    require(re.fullmatch(r"[a-f0-9]{64}", expected), "Expected a lowercase published SHA-256 digest")
    require(file_sha(path) == expected, f"Artifact SHA-256 failed: {path.name}")
    return expected


def load_asset_export(path: Path, expected_digest: str, case: str):
    require(case in CASES, "Unknown native fixture route")
    require(path.is_file() and 0 < path.stat().st_size <= MAX_ZIP, "Use only the original narrow spectrum-native-assets ZIP")
    checked_sha(path, expected_digest)
    with zipfile.ZipFile(path) as z:
        entries = [e for e in z.infolist() if not e.is_dir()]
        require(len(entries) == 12, "Expected nine raw assets and three JSON files; no mixed fixtures or screenshots")
        names = {e.filename: e for e in entries}
        require(len(names) == len(entries), "Duplicate ZIP entry")
        prefix = "" if "library-export-provenance.json" in names else "spectrum-native-assets/"
        require(all(name.startswith(prefix) and re.fullmatch(r"[A-Za-z0-9._-]{1,80}",name[len(prefix):])
                    and not name[len(prefix):].startswith(".") for name in names), "Unsafe or unknown archive path")

        def get(name, limit):
            info = names.get(prefix + name)
            require(info and 0 < info.file_size <= limit, f"Missing or oversized native entry: {name}")
            require(stat.S_IFMT(info.external_attr >> 16) in (0, stat.S_IFREG), f"Not a regular asset: {name}")
            return z.read(info)

        doc_names = ("library-export-provenance.json", "library-manifest.json", "library-asset-digests.json")
        payloads = {name: get(name, 128_000) for name in doc_names}
        provenance, manifest, digests = (json.loads(payloads[name]) for name in doc_names)
        require(provenance == {"scenario":case,"appearance":CASES[case][0],"baseline":BASELINE}, "This is not the selected native case and pinned iOS appearance/baseline")
        require(isinstance(manifest, list) and len(manifest) == 3 and isinstance(digests, dict), "Malformed native media manifest")
        raw = set()
        for row, index in zip(manifest, (2,1,0), strict=True):
            require(isinstance(row, dict) and row.get("index") == index and row.get("title") == TITLES[index]
                    and row.get("artist") == "Spectrum QA" and row.get("sourceAlbum") == "Synthetic Audio QA"
                    and row.get("seconds") == 15, f"Native track metadata/order changed for {index}")
            expected_lrc = LRC_LIQUID if case == "library-liquid" else LRC_SHORT
            lyrics = row.get("lyrics")
            require(isinstance(lyrics,str) and len(lyrics)<=12_000 and sha(lyrics.encode()) == expected_lrc,
                    f"Wrong pinned lyrics branch for {case}")
            patterns = {"audio":rf"fixture-{index}\.wav", "renderedJPEG":rf"art-rendered-{index}\.jpg",
                        "libraryCover":rf"art-library-{index}\.(?:jpg|jpeg|png)"}
            for k, pattern in patterns.items():
                name = row.get(k, "")
                require(isinstance(name,str) and re.fullmatch(pattern, name) and name not in raw,
                        f"Unexpected or duplicate name for {k}: {name}")
                blob = get(name, 1_048_576 if k == "audio" else 8_388_608)
                require(sha(blob) == digests.get(name), f"Native media digest mismatch: {name}")
                if k == "audio":
                    require(len(blob) == 661_544, f"Unexpected native PCM size: {name}")
                    with wave.open(io.BytesIO(blob), "rb") as w:
                        require((w.getnchannels(),w.getsampwidth(),w.getframerate(),w.getnframes(),w.getcomptype())
                                == (1,2,22050,330750,"NONE"), f"Unexpected native PCM format: {name}")
                elif name.endswith(".png"):
                    require(blob.startswith(PNG), f"Not the source PNG: {name}")
                else:
                    require(blob.startswith(b"\xff\xd8") and blob.endswith(b"\xff\xd9"), f"Not the source JPEG: {name}")
                payloads[name] = blob
                raw.add(name)
        require(set(digests) == raw and set(names) == {prefix + name for name in payloads}, "Unexpected export digests or entries")
        return provenance, manifest, digests, payloads


def verified_track_files(queue, native_manifest, digests):
    require(isinstance(queue,list) and len(queue)==3,"Expected only the three imported media-session items")
    paths=[]
    for i, (row,native) in enumerate(zip(queue,reversed(native_manifest),strict=True)):
        require(native["index"]==i and row.get("id")==digests[native["audio"]] and row.get("title")==TITLES[i]
                and row.get("artist")==native["artist"] and row.get("album")==native["sourceAlbum"] and row.get("duration")==15_000,
                "Restored queue metadata does not match the actual media import")
        for field,key in (("uri","audio"),("art","libraryCover")):
            parsed=urlsplit(row[field]); path=unquote(parsed.path)
            require(parsed.scheme=="file" and not (parsed.netloc or parsed.query or parsed.fragment)
                    and re.fullmatch(r"/data/(?:user/0|data)/dev\.magictiles\.android/files/LibraryMedia/[A-Za-z0-9._-]{1,160}",path)
                    and not Path(path).name.startswith("."),"Expected data owned by the disposable app's actual importer")
            paths.append((path,digests[native[key]]))
    return paths


def label_set(node):
    return {part.strip() for field in ("text", "content-desc") for part in node.get(field, "").splitlines() if part.strip()}


def node_bounds(node):
    m=re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]",node.get("bounds", ""))
    b=tuple(map(int,m.groups())) if m else None
    return b if b and b[0]<b[2] and b[1]<b[3] else None


def mini_band(tree,title,control):
    # Bind the original title and transport button to the real bottom-row Next. A catalog
    # row can have the same title or Play action but cannot witness this occurrence.
    group=[(label_set(n), b) for n in tree.iter("node") if n.get("package")==PKG
           and n.get("enabled")=="true" and (b:=node_bounds(n))]
    for tags,next_rect in group:
        l,top,r,bottom=next_rect
        if "Next" not in tags or top <= .73*SIZE[1]:
            continue
        matches=[(labels, b) for labels,b in group if b[1]<bottom and b[3]>top and b[0]<l]
        songs=[b for labels,b in matches if title in labels]
        buttons=[b for labels,b in matches if control in labels]
        if len(set(songs))==1 and len(set(buttons))==1:
            return songs[0],buttons[0],next_rect
    return None


def observed_session(dump,title):
    out=[]
    rows=dump.splitlines()
    for i,line in enumerate(rows):
        match=re.fullmatch(rf"(\s*)package={re.escape(PKG)}\s*",line)
        if not match:
            continue
        indent=match.group(1)
        fields=[]
        for field in rows[i+1:]:
            if not field.startswith(indent) or field.lstrip().startswith("package="):
                break
            fields.append(field.strip())
        if not any(f.startswith("metadata: ") and title in f for f in fields):
            continue
        for f in fields:
            m=re.match(r"^state=PlaybackState\s*\{state=(?:[A-Z_]+\()?([0-9]+)\)?\s*,\s*position=(-?[0-9]+)\b",f)
            if m:
                out.append((int(m[1]),int(m[2])))
    return out[0] if len(out)==1 else None


def fixed_utc_zone(zone, offset):
    # These four system identifiers all denote the same fixed UTC zone with no DST.
    return zone in {"UTC","Etc/UTC","GMT","Etc/GMT"} and offset=="+0000"


def read_phone(repo):
    smoke = repo / "android" / "qa" / "device_smoke.py"
    require(smoke.is_file(), "The Android checkout lacks its native smoke driver")
    original = importlib.util.spec_from_file_location("magic_tiles_original_device_smoke", smoke)
    require(original and original.loader, "Cannot import the native smoke driver")
    module = importlib.util.module_from_spec(original)
    original.loader.exec_module(module)
    return module.Phone


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("case", choices=CASES)
    p.add_argument("native_zip", type=Path)
    p.add_argument("ios_zip_sha256", help="Authentic GitHub Actions artifact SHA-256, not a digest generated from an unknown ZIP")
    p.add_argument("--validate-only", action="store_true", help="Verify only the Mac playback/export input; do not touch an emulator")
    p.add_argument("--repo", type=Path)
    p.add_argument("--android-commit")
    p.add_argument("--apk", type=Path)
    p.add_argument("--apk-sha256")
    p.add_argument("--test-apk", type=Path)
    p.add_argument("--test-apk-sha256")
    p.add_argument("--out", type=Path)
    args = p.parse_args()
    provenance, manifest, digests, payloads = load_asset_export(args.native_zip,args.ios_zip_sha256,args.case)
    if args.validate_only:
        print(json.dumps({"provenance":provenance,"raw_media_sha256":digests},ensure_ascii=False))
        return
    require(all((args.repo,args.android_commit,args.apk,args.apk_sha256,args.test_apk,args.test_apk_sha256,args.out)),
            "Replay needs the Android checkout, exact commit, matching app/test APKs and both correct hashes, and a new output directory")
    require(re.fullmatch(r"[a-f0-9]{40}",args.android_commit), "Need full Android candidate commit")
    head = subprocess.check_output(["git","-C",str(args.repo),"rev-parse","HEAD"],text=True).strip()
    require(head == args.android_commit, "The chosen checkout is not the supplied candidate commit")
    checked_sha(args.apk,args.apk_sha256)
    checked_sha(args.test_apk,args.test_apk_sha256)
    require(not args.out.exists(), "Capture output directory must be new")
    Phone = read_phone(args.repo)
    phone = Phone(os.environ.get("ANDROID_SERIAL",""), args.out)
    require(phone.shell("getprop","ro.kernel.qemu") == "1" or phone.shell("getprop","ro.boot.qemu") == "1",
            "Not a disposable QEMU emulator")
    require(phone.shell("getprop","ro.build.version.sdk") == "35", "Requires Android 15 API 35")
    for pkg in (PKG,f"{PKG}.test"):
        require(not phone.shell("pm","path",pkg,check=False).startswith("package:"), "Refusing to overwrite an installed app/test")
    locale = phone.shell("getprop","persist.sys.locale") or phone.shell("getprop","ro.product.locale")
    require(locale == "en-US", f"Configure en-US on the unused Android 15 AVD first (now {locale})")
    settings = (("wm","size",f"{SIZE[0]}x{SIZE[1]}"),("wm","density",str(DENSITY)),
                ("settings","put","system","font_scale","1.0"),
                ("cmd","uimode","night","yes"),("cmd","connectivity","airplane-mode","enable"),("svc","wifi","disable"),("svc","data","disable"),
                ("input","keyevent","KEYCODE_WAKEUP"),("wm","dismiss-keyguard"))
    for cmd in settings:
        phone.shell(*cmd)
    require(phone.shell("settings","get","global","airplane_mode_on") == "1", "Emulator is not offline")
    deadline=time.monotonic()+12
    while True:
        zone=phone.shell("getprop","persist.sys.timezone")
        offset=phone.shell("date","+%z")
        if fixed_utc_zone(zone,offset):
            break
        require(time.monotonic()<deadline, f"UTC launch zone not observed: device zone={zone!r}, offset={offset!r}")
        time.sleep(.3)
    require(phone.shell("wm","size").splitlines()[-1].endswith(f"{SIZE[0]}x{SIZE[1]}") and
            phone.shell("wm","density").splitlines()[-1].endswith(str(DENSITY)), "Device resolution/density did not apply")
    require(float(phone.shell("settings","get","system","font_scale")) == 1, "Device font scale differs")
    phone.adb("logcat","-c")
    for apk in (args.apk,args.test_apk):
        require(b"Success" in phone.adb("install",str(apk),timeout=130), f"Install failed: {apk.name}")
    phone.shell("run-as",PKG,"mkdir","-p","files/spectrum-native-assets")
    for name,payload in payloads.items():
        cmd = f"run-as {PKG} sh -c 'cat > files/spectrum-native-assets/{name}'"
        subprocess.run(phone.base+["shell","-T",cmd],input=payload,timeout=30,check=True,capture_output=True)
        on_device = phone.adb("exec-out","run-as",PKG,"cat",f"files/spectrum-native-assets/{name}")
        require(sha(on_device)==sha(payload), f"Original bytes were not staged intact: {name}")
    seed = phone.shell("am","instrument","-w","-r","-e","class",TEST,"-e","libraryPair",args.case,RUNNER,timeout=120)
    (args.out/"instrumentation.txt").write_text(seed,encoding="utf-8")
    require(re.search(r"^OK \(1 test\)$",seed,re.M) and not re.search(r"INSTRUMENTATION_FAILED|FAILURES!!!|Process crashed|AssumptionViolatedException",seed),
            "Paired test did not actually execute and pass; see instrumentation.txt")
    _, final_index = CASES[args.case]
    marker = f"NATIVE_LIBRARY_SEEDED case={args.case} selected={final_index} count=3"
    require(marker in phone.adb("logcat","-d","-s","System.out:I").decode(errors="replace"), "App did not verify its paused library bookmark")
    def prefs(name):
        root=ET.fromstring(phone.adb("exec-out","run-as",PKG,"cat",f"shared_prefs/{name}.xml"))
        require(root.tag=="map", f"Malformed preferences: {name}")
        return {n.get("name"):(n.text if n.tag=="string" else n.get("value")) for n in root}

    interface, player, media, library=(prefs(n) for n in ("interface","native_player","magic.settings","library-ui"))
    appearance={"Spectrum":"Spectrum","Apple Music Classic":"IOS18","Apple Music Liquid Glass":"IOS26"}[CASES[args.case][0]]
    require(interface.get("intro.v1")=="true" and interface.get("language")=="en" and interface.get("appearance")==appearance
            and media.get("startupMusic")=="true" and media.get("wordMode")==str(args.case=="library-liquid").lower()
            and library.get("sort")=="Queue" and library.get("reverse")=="false", "Restored presentation state differs")
    queue=json.loads(player.get("queue") or "[]")
    for path, digest in verified_track_files(queue,manifest,digests):
        require(sha(phone.adb("exec-out","run-as",PKG,"cat",path))==digest, "Actual library-owned audio/art was replaced or re-encoded")
    require(player.get("current")==queue[final_index]["id"] and player.get("position")=="0" and player.get("repeat")=="0",
            "Restored player bookmark has the wrong selected item/position/repeat state")
    phone.shell("am","force-stop",PKG)
    phone.launch()
    events=[]
    start=time.monotonic_ns()

    def tap(*labels):
        events.append({"action":"tap", "labels":labels,"before_host_ns":time.monotonic_ns()-start})
        phone.tap(*labels)
        events[-1]["after_idle_host_ns"]=time.monotonic_ns()-start

    def wait_mini(title,control="Play"):
        end=time.monotonic()+14
        while time.monotonic()<end:
            band=mini_band(phone.tree(),title,control)
            if band:
                return band
            time.sleep(.25)
        raise AssertionError(f"Expected a {control!r} miniplayer with {title!r}, not just a Library row")

    def assert_pause(title, *, mini=False):
        phone.element(title)
        phone.element("Play")
        require(phone.element("Pause",expect=False,timeout=1.5) is None,"Selected track unexpectedly started playback")
        if mini:
            wait_mini(title)

    def tap_mini(rect,action):
        l,t,r,b=rect
        events.append({"action":action,"bounds":rect,"before_host_ns":time.monotonic_ns()-start})
        phone.shell("input","tap",str((l+r)//2),str((t+b)//2))

    def wait_media(title,state,zero=False):
        until=time.monotonic()+20
        while time.monotonic()<until:
            current=observed_session(phone.shell("dumpsys","media_session"),title)
            if current and current[0]==state and (not zero or current[1]==0):
                return {"track":title,"android_state":current[0],"position_ms":current[1]}
            time.sleep(.2)
        raise AssertionError(f"Media3 did not confirm {title!r} in state {state} (zero={zero})")

    def classic_transport():
        # Same action class as the Swift library-classic fixture. Production Android
        # gestures restore first at zero; these waits are state barriers, not frame timings.
        first,second=TITLES[:2]
        _,play,_=wait_mini(first)
        tap_mini(play,"mini_play_first")
        playing=wait_media(first,3)
        _,pause,_=wait_mini(first,"Pause")
        tap_mini(pause,"mini_pause_first")
        paused=wait_media(first,2)
        _,_,next_rect=wait_mini(first)
        tap_mini(next_rect,"mini_next_while_paused")
        next_paused=wait_media(second,2,zero=True)
        title_rect,_,_=wait_mini(second)
        l,t,r,b=title_rect; x1=l+12; x2=r-12; y=(t+b)//2
        require(x2-x1>=170,"Mini title hit rectangle cannot clear the 46dp Previous travel threshold")
        events.append({"action":"mini_swipe_right_previous","from":[x1,y],"to":[x2,y],"before_host_ns":time.monotonic_ns()-start})
        phone.shell("input","swipe",str(x1),str(y),str(x2),str(y),"260")
        restored=wait_media(first,2,zero=True)
        wait_mini(first)
        return {"playing":playing,"paused":paused,"next_paused":next_paused,"restored":restored}

    def snapshot(name):
        tree = phone.tree()
        allowed = nodes(tree)
        (args.out/f"{name}.xml").write_bytes(ET.tostring(tree,encoding="utf-8",xml_declaration=True))
        phone.capture(name)
        png=(args.out/f"{name}.png").read_bytes()
        require(png.startswith(PNG) and struct.unpack_from(">II",png,16)==SIZE, "Capture is not native 1206×2622, do not rescale")
        return {"file":f"{name}.png","sha256":sha(png),"app_node_count":len(allowed)}

    def nodes(tree):
        return [n for n in tree.iter("node") if n.get("package")==PKG]

    def assert_order():
        bounds={title:[] for title in TITLES}
        for n in nodes(phone.tree()):
            label=(n.get("text") or "").splitlines()
            label.extend((n.get("content-desc") or "").splitlines())
            match=re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]",n.get("bounds", ""))
            if match:
                for title in bounds:
                    if title in label:
                        bounds[title].append(int(match.group(2)))
        require(all(bounds.values()) and min(bounds[TITLES[0]]) < min(bounds[TITLES[1]]) < min(bounds[TITLES[2]]),
                "Three native title rows were not visible in playlist order")

    shots=[]; mini_witness=None
    try:
        assert_pause(TITLES[final_index])
        if args.case=="library":
            tap("Open library")
            phone.element("MUSIC LIBRARY")
            phone.element("Wave")
            assert_order()
        else:
            if args.case=="library-liquid":
                tap("Previous")  # The seeded endpoint is violet; use actual transport to set up 012 before replaying Next.
                assert_pause(TITLES[0])
            tap("Back")  # Native Apple full-player handle sends the real onClose→Library action; do not poke app state.
            phone.element("Recently Added")
            if args.case=="library-classic":
                for label in ("Playlists","Artists","Albums","Songs","Favorites","FLAC","Wave","Online"):
                    phone.element(label)
                mini_witness=classic_transport()
            if args.case=="library-liquid":
                assert_pause(TITLES[0],mini=True)
                shots.append(snapshot("library-liquid-before-next"))
                tap("Next")  # Real mini-player action; must stay paused on the violet item.
            elif args.case=="artist-liquid":
                tap("Artists")
                tap("Spectrum QA")
                phone.element("In library")
                assert_order()
        assert_pause(TITLES[final_index],mini=True)
        shots.append(snapshot(args.case))
    except (ValueError,RuntimeError,AssertionError,subprocess.TimeoutExpired):
        (args.out/"replay-events.json").write_text(json.dumps(events,indent=2))
        (args.out/"android-crash-buffer.txt").write_bytes(phone.adb("logcat","-b","crash","-d",check=False))
        raise
    crashes=phone.adb("logcat","-b","crash","-d").decode(errors="replace")
    require(f"Process: {PKG}," not in crashes,"App process crashed during the replay")
    report={"schema":1,"scope":"real Android endpoint/state evidence, not paired pixel or motion certificate",
            "native_export":provenance,"ios_export_zip_sha256":args.ios_zip_sha256,"imported_original_media_sha256":digests,
            "android_commit":args.android_commit,"app_apk_sha256":args.apk_sha256,"android_test_apk_sha256":args.test_apk_sha256,
            "android_fingerprint":phone.shell("getprop","ro.build.fingerprint"),"api":35,"locale":locale,"locale_app":"en",
            "timezone":"UTC","timezone_device":zone,"timezone_offset":offset,"density_dpi":DENSITY,"font_scale":1.0,"viewport":SIZE,
            "system_navigation_mode":phone.shell("settings","get","secure","navigation_mode"),"offline":True,
            "selected_track":TITLES[final_index],"transport":"paused","verified_initial_position_ms":0,
            "classic_mini_transport":mini_witness,"events_host_clock_not_frame_barriers":events,"captures":shots}
    (args.out/"replay-evidence.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
    print(json.dumps(report,ensure_ascii=False))


if __name__=="__main__":
    main()
