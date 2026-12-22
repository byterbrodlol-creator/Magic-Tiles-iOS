from copy import deepcopy
from decimal import Decimal
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile

from compare_charts import DIFFICULTY, REFERENCE
from probe_phonon_ingress import (
    CASES, SRC_FILES, SWIFT_SOURCE, charts, compare_maps, digest, pcm_diff, read_cases, read_pcm, stage,
)


def mapset():
    return [
        dict(difficulty=mode, notes=[
            dict(id=0, lane=1, time=Decimal("0.100001"), hold=Decimal("0.600013"), chord=True,
                 slide=0, scrollSpeed=speed, height=Decimal(".225"), bends=[0, 1]),
            dict(id=1, lane=0, time=Decimal("1.000001"), hold=0, chord=False, slide=0,
                 scrollSpeed=speed, height=Decimal(".225"), bends=[]),
        ], onsetUs=[100001, 1000001], holdUs=[600013, 0])
        for mode, speed in DIFFICULTY.items()
    ]


def sample_report():
    return dict(schema="magic-phonon-ingress/v1", platform="ios", referenceCommit=REFERENCE,
                sampleFormat="Float32", endian="little", abi=2, analysisRevision=4, generatorRevision=5,
                candidates=[{"fixture": name} for name in CASES])


class PhononIngressGateTest(unittest.TestCase):
    def test_pcm_counts_every_bit_difference_including_signed_zero(self):
        old = struct.pack("<III", 0x80000000, 0x3f800000, 0)
        new = struct.pack("<II", 0, 0x3f800001)
        out = pcm_diff(old, new)
        self.assertEqual(3, out["changedFloat32Samples"])
        self.assertEqual(dict(index=0, iosBits="80000000", androidBits="00000000"), out["firstDifferent"])
        self.assertFalse(out["exact"])
        self.assertTrue(pcm_diff(old, old)["exact"])

    def test_unordered_lane_missing_or_one_tick_changes_strict_dsp(self):
        reference = mapset()
        for mutation in ("lane", "microsecond", "missing"):
            other = deepcopy(reference)
            if mutation == "microsecond":
                other[0]["notes"][0]["time"] += Decimal("0.000001")
                other[0]["onsetUs"][0] += 1
            if mutation == "lane":
                other[0]["notes"][0]["lane"] = 2
            if mutation == "missing":
                for field in ("notes", "onsetUs", "holdUs"):
                    other[0][field].pop()
            out = compare_maps(charts(reference), charts(other))
            self.assertEqual([False, True, True, True], [x["exact"] for x in out.values()])
        other = deepcopy(reference)
        other[0]["notes"].reverse()
        with self.assertRaises(ValueError):
            charts(other)

    def test_pcm_reader_refuses_nonfinite_chunk_packet_and_sha_corruption(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            path = root / "case.f32le"
            raw = struct.pack("<ff", 0.125, -0.75)
            receipt = dict(fedRate=22050, fedFrames=2, chunkFrameCounts=[1, 1], pcmFile=path.name, pcmSha256=digest(raw))
            path.write_bytes(raw)
            self.assertEqual(raw, read_pcm(root, path.name, receipt))
            for bad in (dict(chunkFrameCounts=[3]), dict(pcmSha256="0" * 64), dict(fedRate=44100), dict(pcmFile="bad")):
                with self.assertRaises(ValueError):
                    read_pcm(root, path.name, dict(receipt, **bad))
            invalid = struct.pack("<ff", float("inf"), 0.0)
            path.write_bytes(invalid)
            with self.assertRaises(ValueError):
                read_pcm(root, path.name, dict(receipt, pcmSha256=digest(invalid)))

    def test_revision_and_unpinned_archive_fail_before_replay(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            archive, prepared = root / "incoming.zip", root / "verified"
            attachments = {f:b"x" for f in SRC_FILES}
            attachments["ios-phonon-ingress.json"] = json.dumps(sample_report()).encode()
            attachments["ios-phonon-source-receipt.json"] = json.dumps(dict(
                schema="native-phonon-ingress-source/v1", referenceCommit=REFERENCE, recordedSource="Native/PhononAudio.swift",
                recordedSourceSha256=SWIFT_SOURCE, qaObservationOnly=True)).encode()
            (root / "inputs.json").write_bytes(attachments["inputs.json"])
            with zipfile.ZipFile(archive, "w") as z:
                for name, payload in attachments.items():
                    z.writestr(name, payload)
                z.writestr("SHA256SUMS", "".join(f"{digest(blob)}  {name}\n" for name, blob in attachments.items()))
                z.writestr("../do-not-extract", b"no")
            sha = digest(archive.read_bytes())
            with self.assertRaises(ValueError):
                stage(archive, "ab" * 32, root, prepared)
            stage(archive, sha, root, prepared)
            self.assertFalse((root / "do-not-extract").exists())
            other = sample_report()
            other["analysisRevision"] = 3
            f = prepared / "ios-phonon-ingress.json"
            f.write_text(json.dumps(other))
            with self.assertRaises(ValueError):
                read_cases(f, "ios")


if __name__ == "__main__":
    unittest.main()
