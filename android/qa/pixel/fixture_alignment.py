#!/usr/bin/env python3
"""Materialize the pinned Swift fixture state and index verified baseline captures. No invented measurements."""
import datetime as dt
import hashlib
import json
from pathlib import Path
import struct
import sys
import zipfile


BASE = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
FIXTURE_HASH = "14d1274a8f34b31a658640cde839c4031abf6ca63f91e56cec9a54f1cf2bc3c1"


def weekly(path):
    raw = Path(path).read_bytes()
    assert hashlib.sha256(raw).hexdigest() == FIXTURE_HASH, "Wrong iOS weekly fixture revision"
    weeks = []
    def nums(value):
        return list(map(int, value.split(",")))
    for line in raw.decode("utf-8").splitlines():
        p = line.split("|")
        kind = p[0]
        if kind == "week":
            day = int(p[1]); count = int(p[2]); per_day = nums(p[3])
            weeks.append(dict(first=dt.date(2026, 11 if day>=16 else 12, day).isoformat(),
                              plays=count, day_seconds=[m*60 for m in per_day],
                              day_plays=([37,44,29,55,49,75,69] if day==14 else [31,35,39,28,39,61,49]),
                              grid_seconds=[],track=[],album=[],artist=[],skips=[]))
            continue
        w = weeks[-1]
        if kind == "hours":
            w["grid_seconds"].append([m*60 for m in nums(p[1])])
            continue
        assert kind in ("track","album","artist") and len(p)==12
        w[kind].append(dict(id=f"{kind}{int(p[1]):03d}",art_seed=int(p[2]),title=p[3],subtitle=p[4],
                           album=p[5],year=p[6],duration_s=float(p[7]),seconds=int(p[8])*60,
                           plays=int(p[9]),unique_tracks=int(p[10]),day_seconds=[m*60 for m in nums(p[11])]))
    assert len(weeks)==5
    for w in weeks:
        assert len(w["grid_seconds"])==7 and all(len(day)==24 for day in w["grid_seconds"])
        assert [sum(day) for day in w["grid_seconds"]]==w["day_seconds"]
        assert sum(r["seconds"] for r in w["track"])==sum(w["day_seconds"])
        assert sum(r["plays"] for r in w["track"])==w["plays"]
    return weeks


def index_png(archive, include):
    originals = {}
    markers={}
    with zipfile.ZipFile(archive) as z:
        for name in z.namelist():
            if name.endswith(".txt") and z.getinfo(name).file_size<2048 and "/" not in name:
                markers[Path(name).stem] = z.read(name).decode().strip()
            if not name.endswith(".png") or not include(name):
                continue
            raw=z.read(name)
            assert raw.startswith(b"\x89PNG\r\n\x1a\n")
            originals[name]=dict(path=name,viewport=list(struct.unpack(">II",raw[16:24])),
                                 sha256=hashlib.sha256(raw).hexdigest())
    return originals, markers


def weekly_cases(index):
    counts=set()
    prefs = []
    for path, entry in sorted(index.items()):
        if not path.startswith("weekly/iphone/"):
            continue
        theme, mode = Path(path).parts[-2], Path(path).stem
        assert theme in ["spectrum","classic","liquid"] and entry["viewport"]==[1206,2622]
        counts.add((theme,mode))
        prefs.append(entry | dict(id=f"weekly-{theme}-{mode}", theme=theme, mode=mode,
                                  current_week={"week-1":1,"week-2":2,"week-3":3,"previous":3}.get(mode,4),
                                  previous_week={"week-1":0,"week-2":1,"week-3":2,"previous":2}.get(mode,3),
                                  compare=mode!="compare-off", hours=mode=="hours", selected_day=1 if mode=="selected-day" else None,
                                  chart=("bars" if mode=="graph" else "table" if mode in ["table","previous"] else "ring"),
                                  category="artist" if mode=="artist" else "album" if mode=="album" else "track",
                                  rank_order="plays" if mode=="sort-plays" else "time", descending=mode!="sort-time-ascending",
                                  section=("top" if mode in ["track","artist","album","detail","expanded","sort-plays","sort-time-ascending"]
                                           else "heat" if mode in ["heat","selected"] else "base"),
                                  expanded=mode=="expanded", detail_first=mode=="detail",
                                  selected_heat_cell=69 if mode=="selected" else None,
                                  story_scene=int(mode[-1]) if mode.startswith("story-") else None))
    assert len(counts)==81 and len(index)-len(counts)==15
    return prefs


def main():
    ios_fixture, weekly_zip, player_zip, out = map(Path, sys.argv[1:])
    a, _=index_png(weekly_zip,lambda n:n.startswith("weekly/"))
    b,markers=index_png(player_zip,lambda n:"/" not in n)
    assert len(b)==39 and all(x["viewport"]==[1206,2622] for x in b.values())
    result=dict(baseline=BASE,weekly_fixture_sha256=FIXTURE_HASH,viewport=[1206,2622],scale=3,
                weekly_profile=dict(user="spectrum",name="Spectrum QA",avatar_seed=50),weekly_locale="ru",
                weekly_weeks=weekly(ios_fixture), cases=weekly_cases(a),
                story_exports=[r for r in a.values() if r["path"].startswith("weekly/exports/")],
                player_screens=[entry | {"marker":markers.get(Path(path).stem)} for path,entry in sorted(b.items())],
                limitation="iOS baseline data and native image inventory only; no Android pair or exact pixel verdict")
    out.write_text(json.dumps(result,ensure_ascii=False,indent=2)+"\n")
    print(f"Validated {len(a)} weekly PNGs (81 native screenshots + 15 exports) and {len(b)} native music PNGs. Canonical five-week state assembled.")

if __name__=="__main__":
    main()
