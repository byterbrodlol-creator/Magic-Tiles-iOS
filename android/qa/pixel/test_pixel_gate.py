#!/usr/bin/env python3
"""Synthetic verifier regression: differentiates exact pink/white frames from altered, missing and stale evidence."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from PIL import Image

from pixel_gate import compare_args


class VerifyGate(unittest.TestCase):
    def prepare(self, root, changed=None, freeze=False, size=(12, 12)):
        fixture = "a"*64
        sha_ios = "b"*40
        shape = dict(schema=1, fixture_sha256=fixture, locale="ru", timezone="UTC", scale=3, viewport=[12,12])
        identity = dict(id="recap-open", theme="Spectrum", state_sha256="c"*64, reduced_motion=False)
        spec = shape | {"ios_baseline": sha_ios,
            "cases":[identity | dict(owned=[2,2,9,10],time_us=[0,16667,33333],minimum_distinct=3)]}
        path=root/"spec.json";path.write_text(json.dumps(spec))
        for side in ("ios", "android"):
            folder=root/side;folder.mkdir()
            frames=[]
            for i, t in enumerate(spec["cases"][0]["time_us"]):
                name=f"{i}.png"
                image=Image.new("RGB",size if side=="android" else (12,12),(21,33,45))
                image.putpixel((3,4), ((0 if side=="android" and freeze else i)*80,100,255))
                if side=="android" and changed is not None:
                    image.putpixel(changed,(1,1,1))
                image.save(folder/name)
                frames.append({"png":name,"sha256":hashlib.sha256((folder/name).read_bytes()).hexdigest(),"t_us":t})
            view=shape | dict(platform=side,commit=sha_ios if side=="ios" else "d"*40,device="fixture",
                               os_build="demo",renderer="fixture",unprofiled_color_space="sRGB",
                               cases=[identity|{"frames":frames}])
            (folder/"capture.json").write_text(json.dumps(view))
        return path,root/"ios",root/"android",root/"result"

    def test_exact_and_ignores_only_declared_chrome(self):
        with tempfile.TemporaryDirectory() as tmp:
            args=self.prepare(Path(tmp),changed=(1,1)); self.assertEqual(compare_args(*args),0)
            report=json.loads((args[-1]/"pixel-report.json").read_text())
            self.assertTrue(report["exact"]);self.assertEqual(report["cases"]["recap-open"]["compared_frames"],3)

    def test_one_pixel_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            args=self.prepare(Path(tmp),changed=(4,4)); self.assertEqual(compare_args(*args),1)
            report=json.loads((args[-1]/"pixel-report.json").read_text())
            self.assertEqual(report["cases"]["recap-open"]["frames"][0]["bounds"],[4,4,5,5])

    def test_missing_frame_is_not_matching(self):
        with tempfile.TemporaryDirectory() as tmp:
            args=self.prepare(Path(tmp));(args[2]/"1.png").unlink()
            with self.assertRaisesRegex(ValueError,"Missing or escaped file"): compare_args(*args)

    def test_rejects_resampling_and_frozen_motion(self):
        with tempfile.TemporaryDirectory() as tmp:
            args=self.prepare(Path(tmp),size=(13,12))
            with self.assertRaisesRegex(ValueError,"Viewport mismatch"): compare_args(*args)
        with tempfile.TemporaryDirectory() as tmp:
            args=self.prepare(Path(tmp),freeze=True)
            with self.assertRaisesRegex(ValueError,"repeated a frozen frame"): compare_args(*args)


if __name__=="__main__":
    unittest.main()
