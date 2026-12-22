"""Host tests for the receipt verifier only; they never manufacture a paired screenshot."""
import json
from pathlib import Path
import tempfile
import unittest
from hashlib import sha256
from verify_loaded_themes import expected_raw_media,pick,png,FIRST

HERE=Path(__file__).resolve().parent
REFERENCE=HERE.parent/"gh-17499607273.zip"
class Checks(unittest.TestCase):
    def test_existing_archive_is_exact_and_all_raw_jpeg_wav_and_lrc_measured(self):
        rows,hashes,raw=expected_raw_media(REFERENCE)
        self.assertEqual(len(hashes),9)
        self.assertEqual(len(rows),3)
        self.assertTrue(rows[-1]['title'].startswith(FIRST))
        self.assertEqual(sha256(raw).hexdigest(),"0e93cb96c190d2533014e18fd7381ac1c5519a205ab51d827aade2b3c97dd443")
    def test_modified_previous_archive_is_rejected(self):
        with tempfile.TemporaryDirectory() as t:
            path=Path(t)/"bad.zip"
            path.write_bytes(REFERENCE.read_bytes()+b"\x00")
            with self.assertRaises(AssertionError):
                expected_raw_media(path)
    def test_a_real_export_name_requires_a_matching_test_identifier_and_uniqueness(self):
        with tempfile.TemporaryDirectory() as t:
            root=Path(t)
            p=root/"real-receipt.json"
            p.write_text("{}")
            group={"testIdentifier":"ApplePlayerUITests/testLoadedSpectrumReferencePair()",
                   "attachments":[{"suggestedHumanReadableName":"loaded-spectrum-receipt_1.json",
                                   "exportedFileName":p.name}]}
            self.assertEqual(pick([group],"testLoadedSpectrumReferencePair","loaded-spectrum-receipt",".json",root),p)
            with self.assertRaises(AssertionError):
                pick([group],"testLoadedLiquidReferencePair","loaded-spectrum-receipt",".json",root)
            with self.assertRaises(AssertionError):
                pick([group,group],"testLoadedSpectrumReferencePair","loaded-spectrum-receipt",".json",root)
    def test_non_png_is_never_an_endpoint(self):
        self.assertFalse(png(b"fake"))
if __name__=="__main__":
    unittest.main()
