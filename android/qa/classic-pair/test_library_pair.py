"""Synthetic unit inputs only; these tests never create visual or device evidence."""
from pathlib import Path
from tempfile import TemporaryDirectory
import io
import json
import unittest
import wave
import zipfile
import xml.etree.ElementTree as ET

from run_library_pair import BASELINE, CASES, PKG, TITLES, load_asset_export, file_sha, sha, verified_track_files, mini_band, observed_session

LRC = "[00:00.00]<00:00.00>Test <00:01.00>lyrics\n[00:03:00]Second sample line\n[00:06.00]Третья строка"


def fake_archive(path:Path, *, case="library-classic", mismatch=False, traversal=False, missing=False):
    blobs={}
    wav=io.BytesIO()
    with wave.open(wav,"wb") as f:
        f.setparams((1,2,22050,0,"NONE","not compressed"))
        f.writeframes(bytes(661_500))
    rows=[]
    for i in (2,1,0):
        row={"index":i,"title":TITLES[i],"artist":"Spectrum QA","sourceAlbum":"Synthetic Audio QA","seconds":15,
             "audio":f"fixture-{i}.wav","renderedJPEG":f"art-rendered-{i}.jpg","libraryCover":f"art-library-{i}.jpg","lyrics":LRC}
        rows.append(row)
        blobs[row["audio"]]=wav.getvalue()
        for k in ("renderedJPEG","libraryCover"):
            blobs[row[k]]=b"\xff\xd8synthetic-unit-fixture\xff\xd9"
    digests={key:sha(blob) for key,blob in blobs.items()}
    if mismatch:
        digests["fixture-0.wav"]="0"*64
    blobs.update({"library-manifest.json":json.dumps(rows).encode(),"library-asset-digests.json":json.dumps(digests).encode(),
                  "library-export-provenance.json":json.dumps({"scenario":case,"appearance":CASES[case][0],"baseline":BASELINE}).encode()})
    if missing:
        blobs.pop("fixture-0.wav")
    if traversal:
        blobs["../fixture-0.wav"]=blobs.pop("fixture-0.wav")
    with zipfile.ZipFile(path,"w",compression=zipfile.ZIP_DEFLATED) as z:
        for name, blob in blobs.items():
            z.writestr("spectrum-native-assets/"+name,blob)
    return file_sha(path)


class StrictLibraryPairInputTest(unittest.TestCase):
    def setUp(self):
        self.temp=TemporaryDirectory()
        self.path=Path(self.temp.name)/"synthetic-unit-input.zip"

    def tearDown(self):
        self.temp.cleanup()

    def test_exact_input_contract(self):
        digest=fake_archive(self.path)
        prov, rows, digests, payloads = load_asset_export(self.path,digest,"library-classic")
        self.assertEqual(prov["baseline"],BASELINE)
        self.assertEqual([x["index"] for x in rows],[2,1,0])
        self.assertEqual((len(digests),len(payloads)),(9,12))

    def test_installed_queue_binds_exact_original_files_and_refuses_other_paths(self):
        digest=fake_archive(self.path)
        _, rows, digests, _=load_asset_export(self.path,digest,"library-classic")
        parent="file:///data/user/0/dev.magictiles.android/files/LibraryMedia/"
        queue=[{"id":digests[n["audio"]],"title":n["title"],"artist":n["artist"],"album":n["sourceAlbum"],"duration":15_000,
                "uri":parent+n["audio"],"art":parent+n["libraryCover"]} for n in reversed(rows)]
        self.assertEqual(len(verified_track_files(queue,rows,digests)),6)
        queue[0]["art"]="file:///data/user/0/dev.magictiles.android/files/LibraryMedia/%2e%2e/avatar.png"
        with self.assertRaisesRegex(ValueError,"owned by the disposable app"):
            verified_track_files(queue,rows,digests)

    def test_reject_artifact_digest(self):
        fake_archive(self.path)
        with self.assertRaisesRegex(ValueError,"Artifact SHA-256"):
            load_asset_export(self.path,"0"*64,"library-classic")

    def test_reject_missing_asset(self):
        digest=fake_archive(self.path,missing=True)
        with self.assertRaisesRegex(ValueError,"nine raw assets"):
            load_asset_export(self.path,digest,"library-classic")

    def test_reject_path_escape_before_reading(self):
        digest=fake_archive(self.path,traversal=True)
        with self.assertRaisesRegex(ValueError,"Unsafe"):
            load_asset_export(self.path,digest,"library-classic")

    def test_reject_inner_digest_even_with_authentic_outer_digest(self):
        digest=fake_archive(self.path,mismatch=True)
        with self.assertRaisesRegex(ValueError,"Native media digest mismatch"):
            load_asset_export(self.path,digest,"library-classic")

    def test_reject_same_assets_wrong_native_case(self):
        digest=fake_archive(self.path)
        with self.assertRaisesRegex(ValueError,"selected native case"):
            load_asset_export(self.path,digest,"artist-liquid")

    def test_reject_short_lyrics_in_liquid_route(self):
        digest=fake_archive(self.path,case="library-liquid")
        with self.assertRaisesRegex(ValueError,"lyrics branch"):
            load_asset_export(self.path,digest,"library-liquid")


class ClassicMiniWitnessTest(unittest.TestCase):
    def test_selects_only_the_real_bottom_row_controls(self):
        root=ET.Element("hierarchy")
        for name,b in ((TITLES[0],"[20,500][720,700]"),("Play","[10,600][130,700]"),
                       (TITLES[0],"[60,2240][880,2280]"),("Play","[885,2196][1012,2332]"),("Next","[1030,2196][1144,2332]")):
            ET.SubElement(root,"node",dict(package=PKG,enabled="true",text=name,bounds=b))
        self.assertEqual(mini_band(root,TITLES[0],"Play"),((60,2240,880,2280),(885,2196,1012,2332),(1030,2196,1144,2332)))
        self.assertIsNone(mini_band(root,TITLES[1],"Play"))
        self.assertIsNone(mini_band(root,TITLES[0],"Pause"))

    def test_transport_witness_cannot_borrow_a_different_package_or_title(self):
        state=lambda code,pos:f"    state=PlaybackState {{state={code}, position={pos}, buffered position=1000}}"
        own=lambda title,code,pos:"\n".join((f"    package={PKG}",f"    metadata: description={title}",state(code,pos)))
        other="\n".join(("    package=com.other.app",f"    metadata: description={TITLES[0]}",state("PLAYING(3)",55)))
        self.assertEqual(observed_session(own(TITLES[0],"PAUSED(2)",0)+"\n"+other,TITLES[0]),(2,0))
        self.assertIsNone(observed_session(own(TITLES[1],2,0)+"\n"+other,TITLES[0]))
        self.assertIsNone(observed_session(own(TITLES[0],2,0)+"\n"+own(TITLES[0],2,0),TITLES[0]))


class FixedUtcAliasTest(unittest.TestCase):
    def test_device_must_really_have_a_fixed_zero_offset_utc_zone(self):
        from run_library_pair import fixed_utc_zone
        for zone in ("UTC","Etc/UTC","GMT","Etc/GMT"):
            self.assertTrue(fixed_utc_zone(zone,"+0000"))
            self.assertFalse(fixed_utc_zone(zone,"+0100"))
        for zone in ("","Europe/London","America/Los_Angeles"):
            self.assertFalse(fixed_utc_zone(zone,"+0000"))


if __name__=="__main__":
    unittest.main()
