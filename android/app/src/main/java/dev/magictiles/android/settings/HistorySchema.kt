package dev.magictiles.android.settings

/** Kept byte-identical to SpectrumDB so iOS accepts exported schemas. */
internal object HistorySchema {
    val tables = listOf(
        """CREATE TABLE media(
  digest TEXT PRIMARY KEY, payload BLOB NOT NULL CHECK(length(payload) BETWEEN 1 AND 1048576)
) WITHOUT ROWID""",
        """CREATE TABLE plays(
  id INTEGER PRIMARY KEY, uuid TEXT UNIQUE NOT NULL CHECK(length(uuid)=36),
  digest TEXT NOT NULL REFERENCES media(digest), started REAL NOT NULL,
  source TEXT NOT NULL CHECK(length(source) BETWEEN 1 AND 1024)
)""",
        """CREATE TABLE events(
  play INTEGER NOT NULL REFERENCES plays(id), seq INTEGER NOT NULL CHECK(seq>0),
  kind TEXT NOT NULL CHECK(kind IN ('start','listen','pause','resume','seek','next','previous','selection','natural','stop','failure','transition')),
  stamp REAL NOT NULL, day INTEGER NOT NULL CHECK(day BETWEEN -100000 AND 1000000),
  hour INTEGER NOT NULL CHECK(hour BETWEEN 0 AND 23),
  zone TEXT NOT NULL CHECK(length(zone) BETWEEN 1 AND 128),
  offset INTEGER NOT NULL CHECK(offset BETWEEN -86400 AND 86400),
  position REAL NOT NULL CHECK(position BETWEEN 0 AND 1000000000),
  seconds REAL NOT NULL CHECK(seconds BETWEEN 0 AND 86400),
  heard REAL NOT NULL CHECK(heard BETWEEN 0 AND 1000000000),
  percent REAL NOT NULL CHECK(percent BETWEEN 0 AND 100),
  PRIMARY KEY(play,seq)
) WITHOUT ROWID"""
    )
    const val index = "CREATE INDEX events_by_day ON events(day,hour)"
    const val reasons = """CREATE TABLE skip_reasons(
  play INTEGER NOT NULL, seq INTEGER NOT NULL,
  reason TEXT NOT NULL CHECK(reason IN ('dislike','later','tired')),
  PRIMARY KEY(play,seq),
  FOREIGN KEY(play,seq) REFERENCES events(play,seq) ON DELETE CASCADE
) WITHOUT ROWID"""
    val all get() = tables + index + reasons
}
