"""Checker-only controls; none of these create or claim actual Android device evidence."""
from copy import deepcopy
import unittest

from check_vion_remaining_case import (AUDIO, AUTHOR, DSP, IOS, METHODS, PACKAGE, SCORES, VION,
                                      check_art, check_receipt, silent_audio)


def mock_art(case, terminal=0, suffix=""):
    method = METHODS[case]
    return "".join(f"INSTRUMENTATION_STATUS: class={PACKAGE}\nINSTRUMENTATION_STATUS: test={method}\n"
                   f"INSTRUMENTATION_STATUS_CODE: {code}\n" for code in (1, terminal)) + "OK (1 test)\n" + suffix


def mock_score(case):
    bank, level, revision, sha, count, custom, backend = SCORES[case]
    key = f"{bank}|{level}|{revision}|{sha}"
    result = {"case": case, "nativeVionSha256": VION, "nativeAuthor": AUTHOR,
              "referenceCommit": IOS, "audioSha256": AUDIO, "nativeBackend": backend,
              "observedEngine": bank, "observedDifficulty": level.upper(),
              "expectedNoteCount": count, "expectedChartKey": key,
              "observed": {"engine": bank, "difficulty": level, "chartKey": key, "fingerprint": AUDIO,
                           "custom": custom, "miss": 1, "wall": 1.2, "completed": False}}
    if case == "phonon-hybrid":
        result["excludedNativeDspKey"] = DSP
    return result


def mock_silent():
    return {"case": "silent-hard", "audioSha256": silent_audio(), "observedDifficulty": "HARD", "observedEngine": "Adaptive",
            "normalReady": True, "hardNoPlayableAttacks": True, "chooserOpened": True,
            "returnedToUnselectedMenu": True, "noStart": True, "guestScoresUnchanged": True,
            "guestScoreRowsBefore": 0, "guestScoreRowsAfter": 0}


class RemainingGate(unittest.TestCase):
    def test_exact_single_actual_case(self):
        for case in METHODS:
            with self.subTest(case=case):
                check_art(mock_art(case), case)
        with self.assertRaises(ValueError):
            check_art(mock_art("phonon-saved"), "phonon-hybrid")

    def test_skip_failure_and_mixed_rejected(self):
        for code in (-4, -3, -2, -1):
            with self.subTest(code=code), self.assertRaises(ValueError):
                check_art(mock_art("adaptive-hard", code), "adaptive-hard")
        with self.assertRaises(ValueError):
            check_art(mock_art("adaptive-hard", suffix=mock_art("phonon-saved")), "adaptive-hard")

    def test_three_distinct_scored_cases(self):
        for case in SCORES:
            with self.subTest(case=case):
                check_receipt(case, mock_score(case))

    def test_reject_stale_wrong_bank_wrong_mode_and_substituted_audio(self):
        for field, value in (("engine", "Adaptive"), ("difficulty", "Hard"), ("fingerprint", "other"),
                             ("custom", False), ("wall", 0), ("owner", "unapproved-account")):
            r = deepcopy(mock_score("phonon-saved"))
            r["observed"][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                check_receipt("phonon-saved", r)

    def test_reject_same_note_count_dsp_and_nonmatching_score_key(self):
        r = mock_score("phonon-hybrid")
        r["observed"]["chartKey"] = DSP
        with self.assertRaises(ValueError):
            check_receipt("phonon-hybrid", r)
        r = mock_score("adaptive-hard")
        r["expectedChartKey"] = r["expectedChartKey"][:-1] + "0"
        with self.assertRaises(ValueError):
            check_receipt("adaptive-hard", r)

    def test_negative_requires_chooser_return_no_start_and_no_new_score(self):
        check_receipt("silent-hard", mock_silent())
        for field, value in (("normalReady", False), ("chooserOpened", False), ("returnedToUnselectedMenu", False),
                             ("noStart", False), ("guestScoresUnchanged", False), ("guestScoreRowsAfter", 1)):
            r = mock_silent()
            r[field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                check_receipt("silent-hard", r)


if __name__ == "__main__":
    unittest.main()
