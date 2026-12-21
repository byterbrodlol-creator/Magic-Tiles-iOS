#!/usr/bin/env python3
"""Stage identical native inputs and three exact Settings only pairs."""
from hashlib import sha256
from pathlib import Path
import json
import shutil
import sys

from PIL import Image

BASE="e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"


def hash_file(path):
    return sha256(path.read_bytes()).hexdigest()


def write(path, value):
    path.write_text(json.dumps(value,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")


def main():
    ios, alignment, root=map(Path,sys.argv[1:])
    assert not root.exists() or not any(root.iterdir()), "Use fresh QA output directory"
    canonical=json.loads(alignment.read_text(encoding="utf-8"))
    native=json.loads((ios/"reference-inventory.json").read_text())
    metrics=json.loads((ios/"weekly-layout-metrics.json").read_text())
    art=ios/"weekly-native-art"
    assert native["commit"]==canonical["baseline"]==BASE and native["viewport"]==canonical["viewport"]==[1206,2622]
    assert native["device"]=="iPhone 17 Pro" and native["locale"]=="ru"
    assert metrics["scale"]==3 and metrics["width"]==402 and metrics["height"]==874
    assert "26.5" in metrics["os"] and metrics["timeZone"] in ["UTC","Etc/UTC"]
    art_hash=json.loads((art/"art-digests.json").read_text())
    for fname,digest in art_hash.items():
        assert Path(fname).name==fname and fname.endswith(".jpg")
        assert hash_file(art/fname)==digest
    fixture_state=dict(weekly_fixture_sha256=canonical["weekly_fixture_sha256"],weekly_profile=canonical["weekly_profile"],
                       art_sha256=art_hash)
    digest=sha256(json.dumps(fixture_state,sort_keys=True,separators=(",",":")).encode()).hexdigest()
    common=dict(schema=1,locale="ru",timezone="UTC",scale=3,viewport=[1206,2622],fixture_sha256=digest)
    ios_rows=[];spec_rows=[]
    lookup={d["name"]:d for d in native["frames"]}
    owned=[round(metrics["safeLeft"]*3),round(metrics["safeTop"]*3),
           1206-round(metrics["safeRight"]*3),2622-round(metrics["safeBottom"]*3)]
    inputs=root/"input"
    reference=root/"ios"
    inputs.mkdir(parents=True)
    reference.mkdir(parents=True)
    shutil.copy(alignment,inputs/"ios-e07a2c2-fixtures.json")
    shutil.copy(ios/"weekly-layout-metrics.json",inputs)
    shutil.copytree(art,inputs/"weekly-native-art")
    for edition,theme in [("spectrum","Spectrum"),("classic","iOS 18"),("liquid","iOS 26")]:
        id=f"weekly-{edition}-settings"
        assert sum(c["id"]==id for c in canonical["cases"])==1
        fixture_settings=dict(mode="settings",appearance=theme,comparison=True,hours=False,motion=True,
                              profile=canonical["weekly_profile"],locale="ru",viewport=common["viewport"],fixture_sha256=digest)
        state=sha256(json.dumps(fixture_settings,sort_keys=True,separators=(",",":")).encode()).hexdigest()
        row=dict(id=id,theme=theme,state_sha256=state,reduced_motion=False)
        spec_rows.append(row|dict(owned=owned,time_us=[0],minimum_distinct=1))
        actual=lookup[f"{edition}/settings"]
        source=ios/actual["png"]
        assert hash_file(source)==actual["sha256"]
        with Image.open(source) as image:
            assert image.size==(1206,2622) and (image.info.get("icc_profile") or "srgb" in image.info), source
        image_path=f"{id}.png"
        shutil.copy(source,reference/image_path)
        ios_rows.append(row|dict(frames=[dict(t_us=0,png=image_path,sha256=actual["sha256"])]))
    write(inputs/"paired-spec.json",common|dict(ios_baseline=BASE,cases=spec_rows))
    write(reference/"capture.json",common|dict(platform="ios",commit=BASE,device=native["device"],os_build=metrics["os"],
                                               renderer="Native SwiftUI iPhone 17 Pro / Xcode 26.6 Simulator compositor",
                                               unprofiled_color_space="sRGB",cases=ios_rows))
    print("Prepared exact Settings-only pair: 3 iOS capture cases and shared, hash checked fixture bytes.")

if __name__=="__main__":
    main()
