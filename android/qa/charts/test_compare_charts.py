from copy import deepcopy
from decimal import Decimal as D
import unittest
from compare_charts import compare, note_stream, ENGINES, CASE_ORDER


def case(engine="Adaptive"):
    return {"fixture": "stable", "ingress": "wav-file", "audioSha256": "a" * 64, "seed": "a" * 16 if engine.startswith("Phonon ") else None,
            "engine": engine, "difficulty": "Normal", "revision": ENGINES[engine], "notes": [
        {"id": 0, "lane": 0, "time": D("0.100001"), "hold": D("0.600013"), "chord": False, "slide": 0,
         "height": D("0.225"), "scrollSpeed": D("0.55"), "bends": [0, 1]},
        {"id": 1, "lane": 1, "time": D("1.2"), "hold": 0, "chord": False, "slide": 0,
         "height": D("0.225"), "scrollSpeed": D("0.55"), "bends": []}]}


def indexed(c):
    return {tuple(c[k] for k in CASE_ORDER): c}


class ChartGateTest(unittest.TestCase):
    def test_exact_and_legacy_slide_roundtrip(self):
        a = case(); b = deepcopy(a); b["notes"][0].update(slide=1, bends=[])
        self.assertEqual("EXACT", compare(indexed(a), indexed(b))["verdict"])

    def test_no_tolerance_for_wire_ticks_or_adaptive_bits(self):
        for engine, offset in (("Phonon DSP", "0.000001"), ("Adaptive", "0.00000000001")):
            a = case(engine); b = deepcopy(a); b["notes"][0]["time"] += D(offset)
            diff = compare(indexed(a), indexed(b))["issues"][0]
            self.assertEqual(("different event stream", 0), (diff["reason"], diff["index"]))

    def test_note_count_order_lane_and_hold_are_mandatory(self):
        a = case(); a["notes"][1]["time"] = a["notes"][0]["time"]
        for mutate in (lambda n: n.reverse(), lambda n: n.pop(), lambda n: n[0].update(lane=2), lambda n: n[0].update(hold=D("0.6"))):
            b = deepcopy(a); mutate(b["notes"])
            self.assertEqual("MISMATCH", compare(indexed(a), indexed(b))["verdict"])

    def test_good_sequences_with_different_revision_or_input_cannot_pass(self):
        a = case()
        for field, update in (("revision", "android-approximation"), ("audioSha256", "b" * 64), ("settings", {"cut": 1.1})):
            b = deepcopy(a); b[field] = update
            self.assertEqual("MISMATCH", compare(indexed(a), indexed(b))["verdict"])

    def test_unsupported_is_visible_and_not_success(self):
        a = case("Phonon 3"); b = deepcopy(a); b.pop("notes"); b["unsupported"] = "model unavailable"
        self.assertIn("not a pass", compare(indexed(a), indexed(b))["issues"][0]["reason"])
        self.assertIn("missing Android", compare(indexed(a), {})["issues"][0]["reason"])

    def test_native_wire_rejects_fraction_and_packed_mismatch(self):
        a = case("Phonon DSP"); a["notes"][0].update(onsetUs=100000)
        with self.assertRaisesRegex(ValueError, "tick differs"):
            list(note_stream(a))
        a["notes"][0].update(time=D("0.100001001"))
        with self.assertRaisesRegex(ValueError, "not aligned"):
            list(note_stream(a))

if __name__ == "__main__":
    unittest.main()
