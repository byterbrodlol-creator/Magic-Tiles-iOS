"""Fail closed on exactly one actual Android ART case and its independent scoped VION receipt."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

from prepare_vion_game_route import AUDIO, AUTHOR, IOS, VION

PACKAGE = "dev.magictiles.android.game.NativeVionGameRouteTest"
METHODS = {
    "adaptive-hard": "adaptiveHardGeneratedAfterPhysicalDifficultyChange",
    "phonon-saved": "phononNormalUsesSavedSignedChartAfterPhysicalEngineChange",
    "phonon-hybrid": "phononNormalUsesNativeHybridWithOnlyWrongBankSaved",
    "silent-hard": "silentHardClearsSelectionAndReturnsFromRealChooserWithoutScore",
}
# Independently serialized from the two immutable native artifacts, using the exact Android
# key field order (never from an Android-selected chart or rounded comparisons).
SCORES = {
    "adaptive-hard": ("Adaptive", "Hard", "2",
        "918093e69b858eafc803199d6248959486cd07988b829b3b68cc03e2434cf476", 8, False, "Adaptive native"),
    "phonon-saved": ("Phonon", "Normal", "p1",
        "fbd390a65c7e4d941f2c6e40e70f3ed35c749d13f454aae805138e5e36874dd5", 5, True, "Signed authored"),
    "phonon-hybrid": ("Phonon", "Normal", "p2",
        "3a21cbb9e66f470d29f8b9957339d1af195be388b2e0e0480ddcab5945ed6d1a", 10, False, "Hybrid"),
}
DSP = "Phonon|Normal|p2|a338ff349dfd8843955a50ba83f935c1a40c616cd85c1cfe89f244c5eeb563f1"


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def silent_audio():
    size = 8 * 22050 * 2
    header = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36+size, b"WAVE", b"fmt ", 16,
                         1, 1, 22050, 44100, 2, 16, b"data", size)
    return hashlib.sha256(header + bytes(size)).hexdigest()


def check_art(raw, case):
    result, record = [], {}
    for line in raw.splitlines():
        if line.startswith("INSTRUMENTATION_STATUS: "):
            key, eq, value = line[len("INSTRUMENTATION_STATUS: "):].partition("=")
            if eq and key in ("class", "test"):
                record[key] = value
        elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
            code = int(line.rsplit(" ", 1)[1])
            result.append((code, record.get("class"), record.get("test")))
            record = {}
    require(result == [(code, PACKAGE, METHODS[case]) for code in (1, 0)],
            "Expected one correct test start and one genuine success, no skip/failure/extra cases")
    require("OK (1 test)" in raw.splitlines(), "No successful single-case Android instrumentation summary")


def check_receipt(case, receipt):
    require(receipt.get("case") == case, "Wrong case receipt")
    if case == "silent-hard":
        require((receipt.get("audioSha256"), receipt.get("observedDifficulty"), receipt.get("observedEngine"))
                == (silent_audio(), "HARD", "Adaptive"), "Wrong silent audio or selected scope")
        require(all(receipt.get(k) is True for k in ("normalReady", "hardNoPlayableAttacks",
            "chooserOpened", "returnedToUnselectedMenu", "noStart", "guestScoresUnchanged")),
            "Missing actual chooser/return/no-Start/stable-witness receipt")
        require(type(receipt.get("guestScoreRowsBefore")) is int and receipt["guestScoreRowsBefore"] == 0
                and type(receipt.get("guestScoreRowsAfter")) is int and receipt["guestScoreRowsAfter"] == 0,
            "Expected stable empty guest score ledger on the disposable AVD")
        return
    bank, level, revision, digest, count, custom, backend = SCORES[case]
    expected = f"{bank}|{level}|{revision}|{digest}"
    require((receipt.get("referenceCommit"), receipt.get("nativeVionSha256"), receipt.get("nativeAuthor"),
             receipt.get("audioSha256"), receipt.get("nativeBackend")) == (IOS, VION, AUTHOR, AUDIO, backend),
            "Wrong native revision/signer, audio or backend")
    require((receipt.get("observedEngine"), receipt.get("observedDifficulty"), receipt.get("expectedNoteCount"),
             receipt.get("expectedChartKey")) == (bank, level.upper(), count, expected),
            "Wrong live Android selection or exact native expectation")
    obs = receipt["observed"]
    require((obs.get("engine"), obs.get("difficulty"), obs.get("chartKey"), obs.get("fingerprint")) ==
            (bank, level, expected, AUDIO) and obs.get("custom") is custom,
            "Actual persisted Android score does not match the precise scoped native chart")
    require(obs.get("owner") is None and type(obs.get("miss")) is int and obs["miss"] > 0
            and type(obs.get("wall")) in (float, int) and obs["wall"] > 0
            and obs.get("completed") is False,
            "Expected a real guest natural miss with positive elapsed audio")
    if case == "phonon-hybrid":
        require(receipt.get("excludedNativeDspKey") == DSP and obs["chartKey"] != DSP,
                "Same-mode DSP fallback cannot pass as native Hybrid")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("case", choices=METHODS)
    cli.add_argument("output", nargs="?", type=Path)
    cli.add_argument("--method", action="store_true")
    args = cli.parse_args()
    if args.method and args.output is None:
        print(f"{PACKAGE}#{METHODS[args.case]}")
    elif args.output is not None and not args.method:
        check_art((args.output / "instrumentation.txt").read_text(), args.case)
        check_receipt(args.case, json.loads((args.output / f"remaining-{args.case}.json").read_text()))
        print(f"{args.case}: independent exact witness passed")
    else:
        cli.error("Choose --method or an output directory")
