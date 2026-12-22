#!/usr/bin/env python3
"""Exercise the bottommost real Classic Library album after the original raw capture."""
import argparse
import json
import os
from pathlib import Path
import time
import xml.etree.ElementTree as ET

from run_library_pair import PKG, TITLES, label_set, mini_band, node_bounds, observed_session, read_phone, require, sha

ALBUM="Synthetic Audio QA"

def find_label(tree, value):
    return [n for n in tree.iter("node") if n.get("package")==PKG and n.get("enabled")=="true"
            and value in label_set(n)]

def ancestors(tree):
    return {element:parent for parent in tree.iter("node") for element in parent.findall("node")}

def witness(tree):
    mini=mini_band(tree,TITLES[0],"Play")
    require(mini is not None, "Original paused Miniplayer is not recognizable")
    _,_,next_rect=mini
    parent=ancestors(tree)
    controls=[n for n in find_label(tree,"Next") if node_bounds(n)==next_rect]
    require(len(controls)==1 and controls[0] in parent, "No unique actual bottom Mini group")
    band=node_bounds(parent[controls[0]])
    require(band is not None and band[0]==0 and band[2]==1206 and band[1]<next_rect[1]<next_rect[3]<=band[3],
            "Cannot observe the full bottom Mini app-owned band")
    labels=find_label(tree,ALBUM)
    require(len(labels)<=1, "Ambiguous bottom album label")
    if not labels:return band,None,None
    node=labels[0]; text=node_bounds(node)
    action=node
    while action in parent and action.get("clickable")!="true":
        action=parent[action]
    c=node_bounds(action)
    require(text is not None and c is not None and action.get("clickable")=="true"
            and c[0]<=text[0]<text[2]<=c[2] and c[1]<=text[1]<text[3]<=c[3],
            "Final Library album is not attached to its real clickable collection")
    return band,text,c

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("repo",type=Path);p.add_argument("library",type=Path)
    a=p.parse_args()
    original=a.library/"library-classic.png"
    receipt=json.loads((a.library/"replay-evidence.json").read_text())
    anchored=next(s for s in receipt["captures"] if s["file"]==original.name)
    source_sha=sha(original.read_bytes())
    require(source_sha==anchored["sha256"], "Must preserve the genuine earlier settled Library PNG")
    Phone=read_phone(a.repo)
    phone=Phone(os.environ.get("ANDROID_SERIAL",""),a.library)
    events=[]
    def state():
        return observed_session(phone.shell("dumpsys","media_session"),TITLES[0])
    def save(name,t):
        (a.library/name).write_bytes(ET.tostring(t,encoding="utf-8",xml_declaration=True))
    require(state()==(2,0), "Exact first item not paused at 0 before testing last album")
    # Start on real settled Library and scroll from a clear content region above actual dock.
    initial=phone.tree()
    band,text,card=witness(initial)
    events.append({"initialMiniBand":band,"initialLabelBounds":text,"initialCardBounds":card})
    for n in range(4):
        t=phone.tree()
        band,text,card=witness(t)
        if text and card and card[3]<=band[1] and text[3]<=band[1]:
            break
        phone.shell("input","swipe","500",str(band[1]-130),"500",str(max(400,band[1]-1030)),"430")
        events.append({"scrollGesture":n+1})
        time.sleep(.65)
    else:
        save("last-row-unmet.xml",t)
        (a.library/"last-row-observed.json").write_text(json.dumps(events,indent=2)+"\n")
        raise ValueError(f"Last actual collection did not clear the Mini hit region: {band},{text},{card}")
    require(band[1]-card[3]>=0 and state()==(2,0),"Last album is still underneath the Mini or transport changed")
    save("last-row-accessible.xml",t)
    x,y=(card[0]+card[2])//2,(card[1]+card[3])//2
    phone.shell("input","tap",str(x),str(y))
    # Same fixture's two later titles were not in home. Both must be visible from opening the actual album.
    phone.element(TITLES[1],timeout=13)
    phone.element(TITLES[2],timeout=13)
    t=phone.tree()
    require(bool(find_label(t,ALBUM)) and state()==(2,0) and mini_band(t,TITLES[0],"Play") is not None,
            "The clicked user action did not open the correct original collection while preserving the Mini")
    save("last-row-opened-album.xml",t)
    require(source_sha==sha(original.read_bytes()), "The fixed-state screenshot was unexpectedly overwritten")
    result={"actualAndroidFinalCollectionOpened":True,"label":ALBUM,"retainedPausedMiniTrack":TITLES[0],
            "retainedPositionMs":0,"albumActualTrackLabels":TITLES[1:],"miniBand":band,"albumLabelBounds":text,
            "albumClickBounds":card,"distanceAboveMiniPx":band[1]-card[3],"actualTouch":[x,y],
            "settledLibraryPngSha256":source_sha,"sourceEvents":events,
            "scope":"Actual Library scrolling and open/paused Mini state, not Apple pixel/motion parity."}
    (a.library/"last-row-observed.json").write_text(json.dumps(result,indent=2,ensure_ascii=False)+"\n")
    print(json.dumps(result,ensure_ascii=False))

if __name__=="__main__":
    main()
