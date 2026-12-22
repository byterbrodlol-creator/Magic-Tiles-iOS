#!/usr/bin/env python3
"""One loaded Apple Classic player endpoint after the approved library-classic replay.
Uses the existing signed installation: no build/install, SAF, provider, or image substitution.
"""
import argparse
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import re
import struct
import time
import zipfile
import xml.etree.ElementTree as ET

BASELINE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
PKG = "dev.magictiles.android"
SIZE = (1206, 2622)
TITLE = "012 / A very long bilingual title · Длинное название с мягкой прокруткой"
ASSET_ZIP = "same-build-library-classic-assets.zip"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def png_size(raw):
    require(raw[:8] == b"\x89PNG\r\n\x1a\n" and raw[12:16] == b"IHDR", "Not a raw screenshot PNG")
    return struct.unpack_from(">II", raw, 16)


def load_pair(bundle, trusted_digest):
    require(re.fullmatch(r"[a-f0-9]{64}", trusted_digest or ""), "Artifact digest must be the authenticated GitHub SHA-256")
    require(0 < bundle.stat().st_size <= 64 * 1024 * 1024 and sha(bundle.read_bytes()) == trusted_digest,
            "Wrong or oversize Mac artifact")
    with zipfile.ZipFile(bundle) as z:
        names = [e for e in z.infolist() if not e.is_dir()]
        require(len(names) <= 12 and len(set(e.filename for e in names)) == len(names)
                and sum(e.file_size for e in names) <= 64 * 1024 * 1024, "Unexpected Mac capture inventory")
        by_base = {e.filename.rsplit('/',1)[-1]:e for e in names}
        original = {"native-classic-evidence.json", "classic.png", "library-classic.png", "classic.state.txt", "library-classic.state.txt",
                    ASSET_ZIP, "classic-ocr.txt", "classic-window.json", "xcode.txt", "runtime.txt"}
        envelope = {"native-classic-shared-export.json", "installed-runtimes.json"}
        require(len(by_base)==len(names) and set(by_base)<=(original|envelope)
                and (not (set(by_base)&envelope) or set(by_base)==original|envelope), "Unexpected Mac capture filename")
        def get(name, limit):
            info=by_base.get(name)
            require(info is not None and 0 < info.file_size <= limit, f"Missing or oversized {name}")
            require(not info.filename.startswith('/') and '..' not in info.filename.split('/'), "Unsafe archive member")
            return z.read(info)
        ios = json.loads(get("native-classic-evidence.json", 100_000))
        if envelope <= set(by_base):
            wrapper = json.loads(get("native-classic-shared-export.json", 100_000))
            require(wrapper.get("schema")=="magic-classic-native-shared-export/v1" and wrapper.get("apple_reference")==BASELINE
                    and wrapper.get("device")=="iPhone 17 Pro" and wrapper.get("runtime_version")=="26.5"
                    and wrapper.get("runtime_build")=="23F77" and wrapper.get("runtime_identifier")==ios.get("runtime")
                    and wrapper.get("fixture_source_test_tapped_sha256")=="b2709ebc8df756283df35358f1b4743dc7250c32ef5780b0f268fb1f653e3382",
                    "Incorrect exact native wrapper or fixture source")
            require(wrapper.get("files")=={n:sha(get(n,24_000_000)) for n in by_base if n!="native-classic-shared-export.json"},
                    "Native wrapper does not bind all observed state, media and runtime files")
            actual=json.loads(get("installed-runtimes.json",2_000_000))["runtimes"]
            require([r["buildversion"] for r in actual if r["isAvailable"] and r["identifier"]==ios["runtime"]]==["23F77"],
                    "Native runtime identifier/build metadata differ")
        screenshot = get("classic.png", 14_000_000)
        library_png = get("library-classic.png", 14_000_000)
        require(png_size(library_png)==SIZE and library_png!=screenshot and sha(library_png)==ios.get("library_png_sha256"), "Unmatched authentic Library endpoint PNG")
        assets = get(ASSET_ZIP, 24_000_000)
        require(ios.get("baseline")==BASELINE and ios.get("scene")=="classic" and ios.get("appearance")=="Apple Music Classic"
                and ios.get("selected")==TITLE and ios.get("artist")=="Spectrum QA" and ios.get("duration_seconds")==15
                and ios.get("expected_elapsed_seconds")==0 and ios.get("fixture_volume")==1.0 and ios.get("locale")=="en-US"
                and ios.get("scale")==3 and tuple(ios.get("viewport", []))==SIZE and png_size(screenshot)==SIZE,
                "Wrong native player state or viewport")
        require(sha(screenshot)==ios.get("png_sha256") and sha(assets)==ios.get("library_assets_zip_sha256"), "Unmatched iOS state/assets")
        native_ocr=get("classic-ocr.txt",8192)
        text=native_ocr.decode().replace(" ","").replace("−","-").replace("–","-")
        require(sha(native_ocr)==ios.get("native_ocr_sha256") and all(x in text for x in ("012","SpectrumQA","0:00","0:15")),
                "Actual iOS screenshot did not prove selected caption and zero/fifteen clock")
        for case in ("classic","library-classic"):
            raw=get(case+".state.txt",4096)
            value=raw.decode()
            require(sha(raw)==ios["source_markers"].get(case) and value.startswith(f"mode={case} ")
                    and "duration=15.0 repeat=0 shuffle=false" in value
                    and (case!="library-classic" or "miniTransport=passed" in value), f"Invalid actual {case} marker")
        if ios.get("ios_window_sha256"):
            window=get("classic-window.json",4096)
            require(sha(window)==ios["ios_window_sha256"] and json.loads(window)==ios.get("ios_insets"),"Native physical window proof differs")
        name=ios["selected_track_library_cover"]
        require(re.fullmatch(r"art-library-0\.(?:png|jpe?g)",name), "Wrong native original cover")
        with zipfile.ZipFile(io.BytesIO(assets)) as fixture:
            info=fixture.getinfo(name)
            require(0 < info.file_size <= 8_388_608,"Invalid cover size")
            cover=fixture.read(info)
        require(sha(cover)==ios["original_native_media_sha256"].get(name), "Original cover digest does not match")
        return ios,screenshot,cover


def verify_classic_mini_transport(witness):
    require(isinstance(witness,dict) and set(witness)=={"playing","paused","next_paused","restored"},
            "Missing real restored Classic Mini transport sequence")
    expected={"playing":(TITLE,3,None),"paused":(TITLE,2,None),
              "next_paused":("Second cover – violet",2,0),"restored":(TITLE,2,0)}
    for key,(title,state,position) in expected.items():
        finding=witness[key]
        if isinstance(finding,dict):
            ms=finding.get("position_ms")
            require(finding.get("track")==title and finding.get("android_state")==state and type(ms) is int
                    and 0<=ms<15000 and (position is None or ms==position), f"Unverified Classic Mini transition: {key}")
        else:
            raise ValueError(f"Missing Classic Mini transition: {key}")


def load_replay(path, native):
    report=json.loads((path/"replay-evidence.json").read_bytes())
    require(report.get("schema")==1 and report.get("native_export")=={
        "baseline":BASELINE,"appearance":"Apple Music Classic","scenario":"library-classic"}
        and report.get("ios_export_zip_sha256")==native["library_assets_zip_sha256"]
        and report.get("imported_original_media_sha256")==native["original_native_media_sha256"]
        and report.get("selected_track")==TITLE and report.get("transport")=="paused" and report.get("verified_initial_position_ms")==0
        and tuple(report.get("viewport",[]))==SIZE and report.get("density_dpi")==480 and report.get("font_scale")==1.0
        and report.get("offline") is True and report.get("api")==35 and report.get("locale")=="en-US", "Library state does not match the same-built native classic fixture")
    verify_classic_mini_transport(report.get("classic_mini_transport"))
    shot=next((x for x in report.get("captures",[]) if x.get("file")=="library-classic.png"),None)
    require(shot is not None and sha((path/shot["file"]).read_bytes())==shot.get("sha256"), "Missing passed real Library replay screenshot")
    return report


STATE=re.compile(r"^state=PlaybackState\s*\{state=(?:[A-Z_]+\()?([0-9]+)\)?\s*,\s*position=(-?[0-9]+)\b")


def selected_session(raw):
    rows=raw.splitlines(); results=[]
    for i,line in enumerate(rows):
        hit=re.fullmatch(rf"(\s*)package={re.escape(PKG)}\s*",line)
        if hit is None:continue
        prefix=hit[1]; fields=[]
        for field in rows[i+1:]:
            if not field.startswith(prefix) or field.lstrip().startswith("package="):break
            fields.append(field.strip())
        if not any(f.startswith("metadata: ") and TITLE in f for f in fields):continue
        for f in fields:
            m=STATE.match(f)
            if m:results.append((int(m[1]),int(m[2])))
    return results[0] if len(results)==1 else None


def bounds(node):
    m=re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]",node.get("bounds",""))
    return tuple(map(int,m.groups())) if m else None


def app_rows(tree):
    for n in tree.iter("node"):
        if n.get("package")!=PKG or n.get("enabled")!="true":continue
        rect=bounds(n)
        if rect and rect[0]<rect[2] and rect[1]<rect[3]:
            ns={s.strip() for key in ("text","content-desc") for s in n.get(key,"").splitlines() if s.strip()}
            yield n,ns,rect


def mini_target(tree):
    rows=list(app_rows(tree)); matches=[]
    for node,names,(l,t,r,b) in rows:
        if t < SIZE[1]*.70 or node.get("clickable")!="true":continue
        names=names.union({label for _,child_labels,child in rows if l<=child[0] and t<=child[1] and child[2]<=r and child[3]<=b for label in child_labels})
        if not any(TITLE in n for n in names):continue
        siblings={label for _,labels,other in rows if other[0]>=r-8 and other[1]<b and other[3]>t for label in labels}
        if {"Play","Next"}<=siblings:matches.append((l,t,r,b))
    require(len(matches)==1,"Expected one real paused miniplayer hit target next to Play/Next, not a catalog row")
    return matches[0]


def cover_target(tree):
    boxes=[r for _,ns,r in app_rows(tree) if any(TITLE in n for n in ns) and r[2]-r[0]>=SIZE[0]*.45
           and abs((r[2]-r[0])-(r[3]-r[1]))<=8 and r[3]<SIZE[1]*.68]
    require(len(set(boxes))==1,"Could not identify the actual matched large artwork bounds")
    return boxes[0]


def painted_original(screenshot, original, rect):
    from PIL import Image,ImageCms,ImageStat
    def rgb(data):
        image=Image.open(io.BytesIO(data)); icc=image.info.get("icc_profile")
        return ImageCms.profileToProfile(image,ImageCms.ImageCmsProfile(io.BytesIO(icc)),ImageCms.createProfile("sRGB"),outputMode="RGB") if icc else image.convert("RGB")
    screen=rgb(screenshot); art=rgb(original)
    require(screen.size==SIZE and art.width==art.height, "Unexpected screenshot or original raster geometry")
    points=((.12,.12),(.5,.23),(.86,.82)); deltas=[]
    for fx,fy in points:
        x,y=round(rect[0]+(rect[2]-rect[0])*fx),round(rect[1]+(rect[3]-rect[1])*fy)
        ix,iy=round(art.width*fx),round(art.height*fy)
        actual=ImageStat.Stat(screen.crop((x-2,y-2,x+3,y+3))).median
        expected=ImageStat.Stat(art.crop((ix-2,iy-2,ix+3,iy+3))).median
        deltas.append(max(abs(a-b) for a,b in zip(actual,expected)))
    require(max(deltas)<=18,"The full-size sleeve is still a placeholder or not the native artwork")
    return deltas


def compare_raw(ios,android):
    from PIL import Image, ImageChops, ImageStat
    # Fixed conservative region excludes both status and gesture indicators. Raw PNGs stay untouched.
    box=(0,234,1206,2450)
    images=[Image.open(io.BytesIO(b)).convert("RGB").crop(box) for b in (ios,android)]
    d=ImageChops.difference(*images)
    changed=sum(pixel!=(0,0,0) for pixel in d.getdata())
    return {"region_pixels":box,"rgb_mean_absolute_error":ImageStat.Stat(d).mean,
            "differing_pixel_fraction":changed/(d.width*d.height),"evaluation":"measure only; not a pixel-match threshold"}


def load_phone(repo, driver):
    spec=importlib.util.spec_from_file_location('paired_library_driver',driver)
    require(spec and spec.loader,"Missing approved Library replay driver")
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    return module.read_phone(repo)


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("native_zip",type=Path);p.add_argument("native_sha256")
    p.add_argument("--validate-only",action="store_true");p.add_argument("--repo",type=Path)
    p.add_argument("--library-driver",type=Path);p.add_argument("--library-evidence",type=Path);p.add_argument("--out",type=Path)
    a=p.parse_args(); native,ios_png,original=load_pair(a.native_zip,a.native_sha256)
    if a.validate_only: print(json.dumps(native,ensure_ascii=False));return
    require(all((a.repo,a.library_driver,a.library_evidence,a.out)) and not a.out.exists(),"Require already-passed matching Library replay and new output directory")
    replay=load_replay(a.library_evidence,native)
    Phone=load_phone(a.repo,a.library_driver);phone=Phone(os.environ.get("ANDROID_SERIAL",""),a.out)
    require(phone.shell("getprop","ro.kernel.qemu")=="1" or phone.shell("getprop","ro.boot.qemu")=="1","Not a disposable emulator")
    require(phone.shell("getprop","ro.build.fingerprint")==replay["android_fingerprint"] and phone.shell("getprop","ro.build.version.sdk")=="35"
            and phone.shell("settings","get","global","airplane_mode_on")=="1"
            and phone.shell("wm","size").splitlines()[-1].endswith("1206x2622")
            and phone.shell("wm","density").splitlines()[-1].endswith("480")
            and float(phone.shell("settings","get","system","font_scale"))==1.0,"Current emulator no longer matches approved replay")
    apk=[x.removeprefix("package:") for x in phone.shell("pm","path",PKG).splitlines() if x.endswith("/base.apk")]
    require(len(apk)==1 and re.fullmatch(r"/data/app/[A-Za-z0-9_~./=-]+/base\.apk",apk[0]),"Could not identify installed APK")
    installed=phone.shell("sha256sum",apk[0]).split()[0]
    require(installed==replay["app_apk_sha256"],"Installed candidate APK differs from the verified replay")
    event=[]
    def tap(rect, label, edge=None):
        l,t,r,b=rect; x=l if edge=="min" else r-1 if edge=="max" else (l+r)//2
        event.append({"label":label,"point":[x,(t+b)//2],"host_monotonic_ns":time.monotonic_ns()})
        phone.shell("input","tap",str(x),str((t+b)//2))
    def session(expect,position=None):
        end=time.monotonic()+14
        while time.monotonic()<end:
            raw=phone.shell("dumpsys","media_session");state=selected_session(raw)
            if state is not None and state[0]==expect and (position is None or state[1]==position):return state,raw
            time.sleep(.15)
        raise ValueError(f"Real selected session did not reach state {expect}, position={position}: {state}")
    def volume():
        value=phone.shell("cmd","media_session","volume","--stream","3","--get")
        m=re.search(r"volume is (\d+) in range \[(\d+)\.\.(\d+)\]",value)
        require(m,"No reliable system output volume evidence")
        return int(m[1]),int(m[3])
    try:
        session(2,0) # Restored selected item must still be paused at zero on the live emulator.
        tap(mini_target(phone.tree()),"actual paused mini → Classic player")
        phone.element("Back");phone.element("Seek");phone.element("Volume")
        tap(bounds(phone.element("Play")),"real player Play on synthetic media")
        playing,_=session(3)
        tap(bounds(phone.element("Pause")),"real player Pause")
        paused_before_seek,_=session(2)
        require(0<paused_before_seek[1]<15_000,"Playback did not actually advance before the measured paused seek")
        tap(bounds(phone.element("Seek")),"return real paused seek to zero",edge="min")
        status,raw_session=session(2,0)
        current,maximum=volume()
        if current!=maximum:tap(bounds(phone.element("Volume")),"match native test’s full output-volume rail",edge="max")
        require(volume()==(maximum,maximum),"Output volume is not matched")
        phone.element("0:00");phone.element("−0:15");phone.element("Play");phone.element("Queue")
        tree=phone.tree();art_rect=cover_target(tree)
        (a.out/"android-classic.xml").write_bytes(ET.tostring(tree,encoding="utf-8",xml_declaration=True))
        phone.capture("android-classic")
        android=(a.out/"android-classic.png").read_bytes()
        require(png_size(android)==SIZE,"Android screenshot was rescaled")
        deltas=painted_original(android,original,art_rect)
        session(2,0)
        (a.out/"android-window-insets.txt").write_text(phone.shell("dumpsys","window","displays",check=False)+"\n")
        (a.out/"android-selected-session.txt").write_text(raw_session+"\n")
        report={"schema":1,"scope":"app-owned settled endpoint, not motion/complete parity", "native_bundle_sha256":a.native_sha256,
                "native_baseline":BASELINE,"native_png_sha256":sha(ios_png),"android_commit":replay["android_commit"],
                "android_apk_sha256":installed,"android_png_sha256":sha(android),"viewport":SIZE,"density_dpi":480,
                "native_insets":native["ios_insets"],"android_insets_dump":"android-window-insets.txt",
                "title":TITLE,"media_session_state":status[0],"position_ms":status[1],"duration_ms":15000,"stream_volume_max":maximum,
                "playing_state":playing[0],"playing_position_ms":playing[1],
                "paused_before_seek_state":paused_before_seek[0],"paused_before_seek_position_ms":paused_before_seek[1],
                "original_sleeve_hash":sha(original),"artwork_bounds":art_rect,"artwork_rgb_sample_error":deltas,
                "actions":event,"raw_frame_difference":compare_raw(ios_png,android)}
        (a.out/"paired-evidence.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")
    except Exception:
        (a.out/"replay-actions.json").write_text(json.dumps(event,indent=2)+"\n")
        (a.out/"android-crash-buffer.txt").write_bytes(phone.adb("logcat","-b","crash","-d",check=False))
        raise


if __name__=="__main__": main()
