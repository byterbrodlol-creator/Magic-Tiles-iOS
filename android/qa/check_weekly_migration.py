#!/usr/bin/env python3
"""Build a synthetic iOS Weekly SQLite snapshot from the real Swift schema.
No committed SQLite/ZIP artifacts or user history. Exercise the Android merge SQL.
"""
import hashlib
import json
from pathlib import Path
import re
import sqlite3
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SWIFT = (ROOT / "Native/Weekly/SpectrumStatistics.swift").read_text()
KOTLIN = (ROOT / "android/app/src/main/java/dev/magictiles/android/settings/ListeningHistory.kt").read_text()
START = KOTLIN.index('d.execSQL("""UPDATE main.plays')
SQL = re.findall(r'd\.execSQL\("""(.*?)"""\)', KOTLIN[START:KOTLIN.index(
    "d.setTransactionSuccessful()", START)], re.DOTALL)
assert len(SQL) == 4
TABLES = [text for text in re.findall(r'"""\n(.*?)\n\s*"""', SWIFT, re.DOTALL)
          if text.lstrip().startswith("CREATE TABLE ")]
SCHEMA = ["\n".join(line[8:] for line in text.splitlines()) for text in TABLES]
INDEX = "CREATE INDEX events_by_day ON events(day,hour)"
PLAY = "A8ADBF4A-2CF6-4906-9385-4AFA98172858"
MEDIA = "B925BA57-14C7-41E0-BCD4-B35389F53364"


def make(path, schema):
    db = sqlite3.connect(path)
    db.execute("PRAGMA foreign_keys=ON")
    for ddl in SCHEMA[:3]:
        db.execute(ddl)
    if schema >= 2:
        db.execute(INDEX)
    if schema == 3:
        db.execute(SCHEMA[3])
    db.execute(f"PRAGMA user_version={schema}")
    return db


def seed(db, pk, label, interval, version, kind="next"):
    payload = json.dumps({
        "trackID": MEDIA, "fingerprint": "a" * 64, "title": label, "artist": "Fixture Artist",
        "album": "Fixture Album", "duration": 193.0, "year": "", "genre": "",
        "hasArtwork": False,
    }, sort_keys=True).encode()
    digest = hashlib.sha256(payload).hexdigest()
    db.execute("INSERT INTO media VALUES(?, ?)", (digest, payload))
    db.execute("INSERT INTO plays VALUES(?, ?, ?, ?, 'fixture')", (pk, PLAY, digest, 1_755_000_000))
    db.execute("INSERT INTO events VALUES(?,1,'listen',1755000030,20300,5,'Europe/Vienna',7200,10,?,?,31)",
               (pk, interval, interval))
    db.execute("INSERT INTO events VALUES(?,2,?,1755000031,20300,5,'Europe/Vienna',7200,10,0,?,31)",
               (pk, kind, interval))
    if version == 3 and kind == "next":
        db.execute("INSERT INTO skip_reasons VALUES(?,2,'dislike')", (pk,))
    db.commit()


def merge(db, path, schema, replace=False):
    db.execute("ATTACH DATABASE ? AS incoming", (str(path),))
    with db:
        if replace:
            for table in ("skip_reasons", "events", "plays", "media"):
                db.execute(f"DELETE FROM main.{table}")
        db.execute("INSERT OR IGNORE INTO main.media SELECT * FROM incoming.media")
        db.execute("INSERT OR IGNORE INTO main.plays(uuid,digest,started,source) SELECT uuid,digest,started,source FROM incoming.plays")
        for statement in SQL[:4 if schema == 3 else 3]:
            db.execute(statement)
    db.execute("DETACH DATABASE incoming")


class WeeklyMigration(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.main = make(":memory:", 3)

    def tearDown(self):
        self.main.close()
        self.temp.cleanup()

    def fixture(self, version, interval, kind="next"):
        path = Path(self.temp.name) / f"weekly-{version}-{interval}.sqlite"
        with make(path, version) as db:
            seed(db, 100 + version, "Remote dated edition", interval, version, kind)
        db.close()
        return path

    def test_schemas_v1_and_v2_migrate(self):
        for version in (1, 2):
            merge(self.main, self.fixture(version, version * 12), version)
            rows = self.main.execute("SELECT kind,day,hour,zone,offset,seconds FROM events ORDER BY seq").fetchall()
            self.assertEqual(rows[0], ("listen", 20300, 5, "Europe/Vienna", 7200, version * 12))
            self.assertEqual(len(rows), 2)

    def test_repeat_merge_keeps_largest_interval_and_reason(self):
        remote = self.fixture(3, 42)
        for _ in range(2):
            merge(self.main, remote, 3)
        merge(self.main, self.fixture(3, 10), 3)
        self.assertEqual(self.main.execute("SELECT COUNT(*),SUM(seconds) FROM events").fetchone(), (2, 42.0))
        self.assertEqual(self.main.execute("SELECT reason FROM skip_reasons").fetchone(), ("dislike",))
        self.assertFalse(self.main.execute("PRAGMA foreign_key_check").fetchall())

    def test_no_reason_applied_to_conflicting_event_type(self):
        seed(self.main, 1, "Local", 55, 3, "selection")
        merge(self.main, self.fixture(3, 10), 3)
        self.assertFalse(self.main.execute("SELECT * FROM skip_reasons").fetchall())
        self.assertEqual(self.main.execute("SELECT kind FROM events WHERE seq=2").fetchone(), ("selection",))

    def test_replace_removes_old_rows_and_retains_archived_values(self):
        seed(self.main, 1, "Local", 55, 3, "selection")
        merge(self.main, self.fixture(3, 10), 3, replace=True)
        self.assertEqual(self.main.execute("SELECT COUNT(*) FROM media").fetchone(), (1,))
        self.assertEqual(self.main.execute("SELECT SUM(seconds) FROM events").fetchone(), (10.0,))
        self.assertEqual(self.main.execute("SELECT reason FROM skip_reasons").fetchone(), ("dislike",))


if __name__ == "__main__":
    unittest.main()
