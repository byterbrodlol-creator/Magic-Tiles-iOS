-- XP is independent of competitive record history. All values use 1/60 XP
-- units, preserving fractional rewards across short sessions and syncs.
CREATE TABLE IF NOT EXISTS account_xp_activity (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    source TEXT NOT NULL CHECK(source IN ('solo','match')),
    attempt_id TEXT NOT NULL,
    day INTEGER NOT NULL,
    units INTEGER NOT NULL CHECK(units BETWEEN 0 AND 36000),
    PRIMARY KEY(account_id,source,attempt_id)
);
CREATE INDEX IF NOT EXISTS account_xp_activity_day ON account_xp_activity(account_id,day);
