#!/usr/bin/env python3
"""Bind unmodified XCTest attachments to the real iOS state and exact Classic raw media."""
from pathlib import Path
from hashlib import sha256
from io import BytesIO
import json
import re
import struct
import sys
import zipfile

BASE="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
CLASSIC_ZIP="e8ff563de4796d03855a8927f9ac7656acf90666bbb0bec3b79c9aedf5d9caed"
CASES={
    "loaded-spectrum":("Spectrum","Spectrum","MUSIC LIBRARY","tap-spectrum-mini","tap-spectrum-library-dock"),
    "loaded-liquid":("iOS 26","Apple Music Liquid Glass","Music library","swipe-mini-up",
                     "short-grabber-stays, long-grabber-dismisses"),
}
FIRST="012 / A very long bilingual title"
LRC_SHA="a8749d7460878f44b5a98379369ec060f41b1ce1cfc0c21324a223b437b2be1f"
def digest(b):return sha256(b).hexdigest()
def load(p):return json.loads(p.read_bytes())
def png(b):
    return b[:8]==b'\x89PNG\r\n\x1a\n' and b[12:16]==b'IHDR' and struct.unpack_from(">II",b,16)==(1206,2622)
def expected_raw_media(archive):
    outer=archive.read_bytes()
    assert digest(outer)==CLASSIC_ZIP,"Classic reference ZIP hash mismatch"
    with zipfile.ZipFile(BytesIO(outer)) as z:
        evidence=json.loads(z.read("native-classic-evidence.json"))
        inner=z.read("same-build-library-classic-assets.zip")
    assert evidence["baseline"]==BASE and digest(inner)==evidence["library_assets_zip_sha256"]
    with zipfile.ZipFile(BytesIO(inner)) as z:
        rows=json.loads(z.read("library-manifest.json"))
        hashes=json.loads(z.read("library-asset-digests.json"))
        assert evidence["original_native_media_sha256"]==hashes
        assert set(hashes)=={r[k] for r in rows for k in ("audio","renderedJPEG","libraryCover")}
        assert all(digest(z.read(n))==h for n,h in hashes.items())
    assert [r["index"] for r in rows]==[2,1,0] and rows[-1]["title"].startswith(FIRST)
    assert all(r["seconds"]==15 and r["artist"]=="Spectrum QA" and
               digest(r["lyrics"].encode())==LRC_SHA for r in rows)
    return rows,hashes,inner

def pick(meta,test,name,ext,attachments):
    found=[]
    for group in meta:
        ident=group["testIdentifier"]
        # The XCTest bundle can qualify the class; don't infer identity from basename or PNG alone.
        if not re.search(r"ApplePlayerUITests[/\.]"+test+r"(?:\(\))?$",ident):
            continue
        for a in group["attachments"]:
            title=a["suggestedHumanReadableName"]
            filename=a["exportedFileName"]
            if re.match(re.escape(name)+r"(?:$|[_. -])",title) and filename.endswith(ext):
                path=attachments/filename
                assert path.parent==attachments and path.is_file() and not path.is_symlink()
                found.append(path)
    assert len(found)==1,(test,name,[p.name for p in found])
    return found[0]

def verify(archive,attachments,docs,summary,binary,patched_fixture,patched_tests,out):
    expected_rows,expected_hashes,canonical=expected_raw_media(archive)
    assert not out.exists()
    result=load(summary)
    assert result["totalTestCount"]==2 and result["passedTests"]==2 and result["failedTests"]==0 and result["skippedTests"]==0
    assert result.get("expectedFailures",0)==0
    meta=load(attachments/"manifest.json")
    screen_hashes=set()
    files={}
    outcomes={}
    for lane,(selected,appearance,header,opened,returned) in CASES.items():
        test="testLoadedLiquidReferencePair" if lane=="loaded-liquid" else "testLoadedSpectrumReferencePair"
        raw=docs/"spectrum-native-assets"/lane
        rows=load(raw/"library-manifest.json")
        assert rows==expected_rows,(lane,"Canonical track metadata/lyrics/order mismatch")
        assert set(p.name for p in raw.iterdir())==set(expected_hashes)|{"library-manifest.json"}
        for n,h in expected_hashes.items():
            f=raw/n
            assert not f.is_symlink() and digest(f.read_bytes())==h,(lane,n,"Not the exact previous native asset")
        f=docs/(lane+"-native-window.json")
        window=load(f)
        assert window["appearanceRaw"]==appearance and window["appearanceEffective"]==appearance,window
        assert [window[k] for k in ("width","height","scale","top","bottom","left","right")]==[402,874,3,62,34,0,0],window
        assert window["locale"] in {"en_US","en-US"} and window["timeZone"] in {"UTC","GMT","Etc/UTC"},window
        files[lane+"-native-window.json"]=f.read_bytes()
        f=pick(meta,test,lane+"-receipt",".json",attachments)
        receipt=load(f)
        assert receipt["schema"]=="magic-ios-loaded-theme-xcui/v1" and receipt["slug"]==lane
        assert receipt["appearanceLabel"]==selected and receipt["appearanceAXSelected"] is True
        assert receipt["previousAppearanceAXSelected"] is False and receipt["libraryHeader"]==header
        assert receipt["firstTitlePrefix"]==FIRST and receipt["nextTitlePrefix"]=="Second cover"
        assert receipt["pausedClockAtEndpoints"] in {"00:00","0:00"}
        assert receipt["viewportPt"]==[402,874] and receipt["physicalOpen"]==opened
        assert receipt["physicalReturn"]==returned and receipt["samePausedSeekOnReopen"] is True
        assert receipt["physicalMiniPlayPauseNext"] is True and receipt["noFrameTimingClaim"] is True
        seconds=receipt["physicalSeekClock"].split(":")
        assert len(seconds)==2 and int(seconds[0])==0 and int(seconds[1]) in range(3,11)
        files[lane+"-receipt.json"]=f.read_bytes()
        digests={}
        for scene in ("library","player"):
            name=lane+"-"+scene
            data=pick(meta,test,name,".png",attachments).read_bytes()
            assert png(data),(name,"not an unscaled iPhone 17 Pro compositor capture")
            h=digest(data)
            assert h not in screen_hashes,(name,"duplicate or stale compositor output")
            screen_hashes.add(h)
            files[name+".png"]=data
            digests[scene]=h
        outcomes[lane]={"appearance":appearance,"states":digests,"actualNativeWindow":window,
                        "proofOfPhysicalActions":receipt}
    # Reuse the already audited original file format rather than making four copies.
    files["same-build-verified-classic-assets.zip"]=canonical
    report={"schema":"magic-ios-loaded-theme-native-pair/v1","baseline":BASE,
            "system":"iPhone 17 Pro, iOS 26.5 (23F77), Xcode 26.6",
            "binarySha256":digest(binary.read_bytes()),"fixtureSha256":digest(patched_fixture.read_bytes()),
            "xcuiTestSourceSha256":digest(patched_tests.read_bytes()),"preservedClassicArchiveSha256":CLASSIC_ZIP,
            "exactOriginalNativeMediaHashes":expected_hashes,"fixtureRecipients":outcomes,
            "xctest":{"pass":2,"skip":0,"fail":0},"sha256":{n:digest(b) for n,b in files.items()},
            "scope":"Actual native iOS loaded endpoints and sampled gesture state effects only. No Android/pixel/motion/timing verdict. Attachments are original unwarped compositor PNGs."}
    out.mkdir()
    for n,b in files.items(): (out/n).write_bytes(b)
    (out/"native-loaded-themes-evidence.json").write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")

if __name__=="__main__":
    verify(*map(lambda x:Path(x).resolve(),sys.argv[1:]))
