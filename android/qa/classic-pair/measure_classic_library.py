#!/usr/bin/env python3
"""Measure hand-picked Classic Library text anchors in raw paired screenshots. Not a pixel gate."""
from __future__ import annotations

import argparse
import csv
import importlib.util
import io
import json
from pathlib import Path
import struct
import subprocess
import zipfile

from run_library_pair import SIZE, TITLES, PNG, require, sha

# Measured in native pixels. Domains distinguish duplicate labels in header/dock without moving either image.
ANCHORS={"heading":("Music library",80,650),"playlists":("Playlists",360,1900),"artists":("Artists",360,1900),
         "albums":("Albums",360,1900),"songs":("Songs",360,1900),"favorites":("Favorites",360,1900),
         "flac":("FLAC",360,1900),"wave":("Wave",360,1900),"online":("Online",360,1900),
         "recently_added":("Recently Added",1300,2200),"mini_title_prefix":("012",2050,2410),
         "library_dock":("Music library",2330,2600),"player_dock":("Player",2330,2600),
         "settings_dock":("Settings",2330,2600)}


def measure(shot):
    require(shot[:8]==PNG and struct.unpack_from(">II",shot,16)==SIZE,"Native 1206×2622 PNG required (no rescaling)")
    run=subprocess.run(["tesseract","stdin","stdout","--psm","11","tsv"],input=shot,capture_output=True,check=True,timeout=25)
    lines={}
    for row in csv.DictReader(io.StringIO(run.stdout.decode()),delimiter="\t"):
        text=row.get("text")
        if row.get("level")=="5" and text and text.strip():
            key=tuple(row[k] for k in ("page_num","block_num","par_num","line_num"))
            x,y,w,h=(int(row[k]) for k in ("left","top","width","height"))
            lines.setdefault(key,[]).append((text.casefold(),(x,y,x+w,y+h)))
    result={}
    for name,(label,low,high) in ANCHORS.items():
        words=label.casefold().split();matches=[]
        for tokens in lines.values():
            for i in range(len(tokens)-len(words)+1):
                choice=tokens[i:i+len(words)]
                if [word for word,_ in choice]!=words:
                    continue
                rects=[rect for _,rect in choice]
                box=(min(r[0] for r in rects),min(r[1] for r in rects),max(r[2] for r in rects),max(r[3] for r in rects))
                if low<=box[1]<=high:
                    matches.append(box)
        result[name]=matches[0] if len(set(matches))==1 else None
    return result


def load_player_tools(path):
    spec=importlib.util.spec_from_file_location("same_built_player_pair",path)
    require(spec and spec.loader,"Path to same-built paired player harness required")
    module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    return module


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("native_zip",type=Path);p.add_argument("authenticated_native_sha256")
    p.add_argument("--player-tools",type=Path,required=True)
    p.add_argument("--android-evidence",type=Path,required=True)
    args=p.parse_args()
    player=load_player_tools(args.player_tools)
    native,_,_=player.load_pair(args.native_zip,args.authenticated_native_sha256)
    replay=player.load_replay(args.android_evidence,native)
    transport=replay.get("classic_mini_transport") or {}
    require(transport.get("restored")=={"track":TITLES[0],"android_state":2,"position_ms":0}
            and transport.get("playing",{}).get("android_state")==3
            and transport.get("next_paused")=={"track":TITLES[1],"android_state":2,"position_ms":0},
            "Exact Classic Mini A/B/restore stimulus absent")
    with zipfile.ZipFile(args.native_zip) as z:
        names=[name for name in z.namelist() if name.rsplit('/',1)[-1]=="library-classic.png"]
        require(len(names)==1,"Expected one same-built authenticated native Library PNG")
        original=z.read(names[0]);require(sha(original)==native["library_png_sha256"],"Native Library digest mismatch")
    android=(args.android_evidence/"library-classic.png").read_bytes() # load_replay already verifies this hash.
    a,b=measure(original),measure(android)
    delta={k:[bb-aa for aa,bb in zip(a[k],b[k],strict=True)] if a[k] is not None and b[k] is not None else None for k in a}
    print(json.dumps({"scope":"OCR app-owned text bounds only; native rendering/safe areas/repeated tap timing evaluated separately",
                      "native_png_sha256":sha(original),"android_png_sha256":sha(android),"viewport":SIZE,
                      "bounds_px": "left, top, right, bottom; null means OCR did not identify a unique anchor",
                      "ios":a,"android":b,"android_minus_ios_px":delta,
                      "native_window_observation":native.get("ios_insets"),"android_navigation_mode":replay.get("system_navigation_mode"),
                      "exact_pixel_parity_claimed":False},ensure_ascii=False,indent=2))


if __name__=="__main__":
    main()
