#!/usr/bin/env python3
"""Authenticate the shared original artwork/media/scene before the emulator is touched."""
import argparse
import hashlib
import json
from pathlib import Path
import zipfile

from replay_classic_player import ASSET_ZIP, load_pair, require
from run_library_pair import load_asset_export


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("archive",type=Path);p.add_argument("outer_sha")
    p.add_argument("inner_sha");p.add_argument("out",type=Path)
    a=p.parse_args()
    native, ios, original=load_pair(a.archive,a.outer_sha)
    require(a.inner_sha==native.get("library_assets_zip_sha256"),"Wrong published same-build inner SHA")
    require(native.get("ios_insets") and native.get("ios_window_sha256"),"No actual native safe-area/window observation")
    require(a.out.is_dir() and not (a.out/ASSET_ZIP).exists(),"Refuse to replace previously staged inputs")
    with zipfile.ZipFile(a.archive) as z:
        matches=[x for x in z.namelist() if x.rsplit("/",1)[-1]==ASSET_ZIP]
        require(len(matches)==1,"Wrong exact inner asset archive inventory")
        child=z.read(matches[0])
    require(hashlib.sha256(child).hexdigest()==a.inner_sha,"Lost original inner bytes")
    (a.out/ASSET_ZIP).write_bytes(child)
    provenance,_,raw,_=load_asset_export(a.out/ASSET_ZIP,a.inner_sha,"library-classic")
    require(raw==native["original_native_media_sha256"] and hashlib.sha256(original).hexdigest()==
            raw[native["selected_track_library_cover"]],"The two native endpoints do not share these original source assets")
    print(json.dumps({"scope":"genuine native endpoint/source-media admission; no Android installation",
                      "outer_zip_sha256":a.outer_sha,"inner_zip_sha256":a.inner_sha,
                      "provenance":provenance,"raw_media_sha256":raw,"native_window":native["ios_insets"],
                      "native_library_png_sha256":native["library_png_sha256"],"native_player_png_sha256":hashlib.sha256(ios).hexdigest()},
                     ensure_ascii=False,indent=2))


if __name__=="__main__":
    main()
