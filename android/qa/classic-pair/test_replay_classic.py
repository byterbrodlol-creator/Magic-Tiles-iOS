import io
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile
import xml.etree.ElementTree as ET

import replay_classic_player as r


def row(pkg, state, title, position=0):
    return f'      package={pkg}\n      state=PlaybackState {{state={state}, position={position}, speed=0.0}}\n      metadata: size=3, description={title}\n'


def node(text, bounds, clickable="true", prop="text"):
    return f'<node package="{r.PKG}" enabled="true" clickable="{clickable}" {prop}="{text}" bounds="{bounds}"/>'


class ClassicReplayTest(unittest.TestCase):
    def test_requires_the_real_miniplayer_breadcrumb_to_restore_same_recording_paused_at_zero(self):
        def w(title,state,position):return {"track":title,"android_state":state,"position_ms":position}
        evidence={"playing":w(r.TITLE,3,121),"paused":w(r.TITLE,2,238),
                  "next_paused":w("Second cover – violet",2,0),"restored":w(r.TITLE,2,0)}
        r.verify_classic_mini_transport(evidence)
        changed={**evidence,"restored":w(r.TITLE,2,1)}
        with self.assertRaisesRegex(ValueError,'restored'):r.verify_classic_mini_transport(changed)
        changed={**evidence,"next_paused":w(r.TITLE,2,0)}
        with self.assertRaisesRegex(ValueError,'next_paused'):r.verify_classic_mini_transport(changed)

    def test_selects_exact_app_and_title_and_rejects_ambiguous_sessions(self):
        good=row(r.PKG,"PAUSED(2)",r.TITLE)
        self.assertEqual(r.selected_session(row("other.pkg","PLAYING(3)",r.TITLE)+good),(2,0))
        self.assertEqual(r.selected_session(row(r.PKG,"3",r.TITLE,117)),(3,117))
        self.assertIsNone(r.selected_session(good+good))
        self.assertIsNone(r.selected_session(row(r.PKG,"PAUSED(2)","A different recording")))

    def test_mini_action_requires_its_actual_trailing_buttons_and_never_uses_duplicate_library_title(self):
        upper=node(r.TITLE,"[10,350][1000,470]")
        sleeve=node(r.TITLE,"[60,2390][840,2535]")
        siblings=node("Play","[840,2390][980,2535]")+node("Next","[980,2390][1120,2535]")
        self.assertEqual(r.mini_target(ET.fromstring(f'<hierarchy>{upper+sleeve+siblings}</hierarchy>')),(60,2390,840,2535))
        with self.assertRaises(ValueError):
            r.mini_target(ET.fromstring(f'<hierarchy>{upper+sleeve}</hierarchy>'))

    def test_large_art_node_uses_bounds_and_not_same_text_caption(self):
        art=node(r.TITLE,"[175,400][1035,1260]",prop="content-desc")
        label=node(r.TITLE,"[60,1500][740,1590]")
        self.assertEqual(r.cover_target(ET.fromstring(f'<hierarchy>{art+label}</hierarchy>')),(175,400,1035,1260))
        with self.assertRaises(ValueError):r.cover_target(ET.fromstring(f'<hierarchy>{label}</hierarchy>'))

    def test_mac_pair_verifies_hash_clock_and_original_cover_even_for_a_valid_matching_manifest(self):
        # Fabricated headers/blobs exercise only the offline verifier. Never fed to Android or the paired raster estimator.
        png=b'\x89PNG\r\n\x1a\n'+b'\x00\x00\x00\x0dIHDR'+struct.pack('>II',*r.SIZE)
        library_png=png+b'distinct library parser fixture bytes'
        cover=b'hermetic test bytes'
        states={c:f'mode={c} wave=true duration=15.0 repeat=0 shuffle=false miniTransport=passed\n'.encode() for c in ('classic','library-classic')}
        ocr='012 caption\nSpectrum QA\n0:00\n−0:15\n'.encode()
        fixture=io.BytesIO()
        with zipfile.ZipFile(fixture,'w') as z:z.writestr('art-library-0.jpg',cover)
        zipped=fixture.getvalue()
        native={"baseline":r.BASELINE,"scene":"classic","appearance":"Apple Music Classic","selected":r.TITLE,"artist":"Spectrum QA",
                "duration_seconds":15,"expected_elapsed_seconds":0,"fixture_volume":1.0,"locale":"en-US","scale":3,"viewport":r.SIZE,
                "png_sha256":r.sha(png),"library_png_sha256":r.sha(library_png),"library_assets_zip_sha256":r.sha(zipped),"native_ocr_sha256":r.sha(ocr),
                "source_markers":{k:r.sha(v) for k,v in states.items()},"selected_track_library_cover":"art-library-0.jpg",
                "original_native_media_sha256":{"art-library-0.jpg":r.sha(cover)}}
        with tempfile.TemporaryDirectory() as tmp:
            file=Path(tmp)/'fake.zip'
            def write():
                with zipfile.ZipFile(file,'w') as z:
                    z.writestr('classic.png',png);z.writestr('library-classic.png',library_png);z.writestr('native-classic-evidence.json',json.dumps(native))
                    for key,v in states.items():z.writestr(f'{key}.state.txt',v)
                    z.writestr(r.ASSET_ZIP,zipped);z.writestr('classic-ocr.txt',ocr)
            write()
            self.assertEqual(r.load_pair(file,r.sha(file.read_bytes()))[2],cover)
            with self.assertRaises(ValueError):r.load_pair(file,'2'*64)
            native['library_png_sha256']=r.sha(png);write()
            with self.assertRaisesRegex(ValueError,'Library endpoint'):r.load_pair(file,r.sha(file.read_bytes()))
            native['library_png_sha256']=r.sha(library_png)
            native['native_ocr_sha256']='f'*64;write()
            with self.assertRaises(ValueError):r.load_pair(file,r.sha(file.read_bytes()))

            with self.subTest("strict shared native provenance envelope (hermetic parser only)"):
                native["native_ocr_sha256"]=r.sha(ocr)
                native["runtime"]="com.apple.CoreSimulator.SimRuntime.iOS-26-5"
                write()
                with zipfile.ZipFile(file) as z:
                    originals={n:z.read(n) for n in z.namelist()}
                originals.update({"classic-window.json":b"{}", "xcode.txt":b"Xcode 26.6",
                                  "runtime.txt":native["runtime"].encode(),
                                  "installed-runtimes.json":json.dumps({"runtimes":[{
                                      "isAvailable":True,"identifier":native["runtime"],"buildversion":"23F77"}]}).encode()})
                wrapper={"schema":"magic-classic-native-shared-export/v1","apple_reference":r.BASELINE,"device":"iPhone 17 Pro",
                         "runtime_version":"26.5","runtime_build":"23F77","runtime_identifier":native["runtime"],
                         "fixture_source_test_tapped_sha256":"b2709ebc8df756283df35358f1b4743dc7250c32ef5780b0f268fb1f653e3382",
                         "files":{n:r.sha(b) for n,b in originals.items()}}
                def wrap(capture_files):
                    with zipfile.ZipFile(file,"w") as z:
                        for k,b in capture_files.items():z.writestr(k,b)
                        z.writestr("native-classic-shared-export.json",json.dumps(wrapper))
                wrap(originals)
                self.assertEqual(r.load_pair(file,r.sha(file.read_bytes()))[2],cover)
                tampered={**originals,"runtime.txt":b"wrong"}
                wrap(tampered)
                with self.assertRaisesRegex(ValueError,"does not bind"):r.load_pair(file,r.sha(file.read_bytes()))
                del tampered["installed-runtimes.json"]
                wrap(tampered)
                with self.assertRaisesRegex(ValueError,"Unexpected Mac capture filename"):r.load_pair(file,r.sha(file.read_bytes()))
