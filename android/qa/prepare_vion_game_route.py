"""Rebind two unchanged verified iOS QA artifacts; never synthesize replacement goldens."""
import hashlib
import json
from pathlib import Path
import sys
import zipfile

IOS = "e07a2c285e634eeea2bf9cfe3c03776a412dbaa0"
AUDIO = "c8353858bdbecbbda5086ee219af6496f8f5ffb98a8e2eb93fff661957fde643"
VION = "3f92844d24a21b408f7d769e4e766a09d16d73058153033a6febb4658e8e80e2"
SIGNED_ZIP = "4c89cc6308fcb86e2f7c3482b293508b3c3a6e5415f6483b41fbc18d5872f11b"
CHART_ZIP = "e85741c464bded07d5ab815daa7b3909febf9ef518a3d7526d2afc634f7373d0"
AUTHOR = "393ee4e478e396f31c4a80a500611e7d7324dc5c57c1148c9cc31f12392e81fb"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read(archive, name, digest, maximum=2_000_000):
    require(archive.namelist().count(name) == 1, f"Missing or ambiguous member: {name}")
    require(archive.getinfo(name).file_size <= maximum, f"Oversized member: {name}")
    data = archive.read(name)
    require(sha(data) == digest, f"Unexpected member bytes: {name}")
    return data


def prepare(export_zip, chart_zip, output):
    require(sha(export_zip.read_bytes()) == SIGNED_ZIP, "Wrong signed iOS source archive")
    require(sha(chart_zip.read_bytes()) == CHART_ZIP, "Wrong iOS generator source archive")
    with zipfile.ZipFile(export_zip) as archive:
        vion = read(archive, "ios-export.vion", VION)
        authored = json.loads(read(archive, "ios-vion-capture.json",
            "3e07d9f0058505f918281dd1f4eaff7a56c7b87751e8f041b06af38e63651e67"))
    with zipfile.ZipFile(chart_zip) as archive:
        chart = json.loads(read(archive, "chart-reference/ios-chart-capture.json",
            "8859ae1740c454a38ecebdd59e98002b7d9df03f5abee2cc868ebe1016437330"))
    for source in (authored, chart):
        require(source["referenceCommit"] == IOS and source["platform"] == "ios", "Wrong native revision")
    authored = authored["vionExport"]
    require((authored["mode"], authored["audioSha256"], authored["author"], authored["artifactFileSha256"],
             len(authored["notes"])) == ("Normal", AUDIO, AUTHOR, VION, 5), "Wrong independently authored map")

    def selection(engine, level, backend, revision, count):
        rows = [r for r in chart["cases"] if r["fixture"] == "polyphonic" and r["ingress"] == "wav-file"
                and r["engine"] == engine and r["difficulty"] == level]
        require(len(rows) == 1, f"Missing/ambiguous native map: {engine}/{level}")
        row = rows[0]
        require((row["actualBackend"], row["revision"], row["audioSha256"], len(row["notes"])) ==
                (backend, revision, AUDIO, count), f"Wrong native backend or waveform: {engine}/{level}")
        return row

    output.mkdir(parents=True, exist_ok=True)
    (output / "ios-export.vion").write_bytes(vion)
    data = {"referenceCommit": IOS, "authored": authored,
            "adaptiveHard": selection("Adaptive", "Hard", "Adaptive native", "legacy-analysis2-rules-e07a2c2", 8),
            "phononNormal": selection("Phonon 2", "Normal", "Hybrid", "phonon-abi2-analysis4-generator5-basic-pitch-fa5997af", 10),
            "phononNormalDsp": selection("Phonon DSP", "Normal", "DSP fallback", "phonon-abi2-analysis4-generator5-dsp", 10)}
    (output / "selection-goldens.json").write_text(json.dumps(data, ensure_ascii=False) + "\n", encoding="utf-8")
    print("Validated immutable signed Normal, generated Adaptive Hard and distinct Hybrid and DSP Normal native receipts.")


if __name__ == "__main__":
    prepare(*map(Path, sys.argv[1:]))
