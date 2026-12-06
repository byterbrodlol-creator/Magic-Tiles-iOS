CREATE TABLE IF NOT EXISTS accounts (
    id TEXT PRIMARY KEY NOT NULL,
    username TEXT NOT NULL UNIQUE,
    nickname TEXT NOT NULL,
    avatar TEXT NOT NULL DEFAULT 'music.note',
    avatar_jpeg TEXT,
    password_hash TEXT NOT NULL,
    password_salt TEXT NOT NULL,
    password_version INTEGER NOT NULL DEFAULT 1,
    created_ms INTEGER NOT NULL,
    profile_revision INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS account_sessions (
    id TEXT PRIMARY KEY NOT NULL,
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    access_hash TEXT NOT NULL UNIQUE,
    access_expires_ms INTEGER NOT NULL,
    refresh_hash TEXT NOT NULL UNIQUE,
    refresh_expires_ms INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS account_sessions_owner ON account_sessions(account_id);

CREATE TABLE IF NOT EXISTS account_recovery (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    code_hash TEXT NOT NULL,
    used_ms INTEGER,
    PRIMARY KEY (account_id, code_hash)
);

CREATE TABLE IF NOT EXISTS account_play_records (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    id TEXT NOT NULL,
    fingerprint TEXT NOT NULL,
    difficulty TEXT NOT NULL,
    engine TEXT NOT NULL,
    chart_key TEXT NOT NULL,
    score INTEGER NOT NULL,
    perfect INTEGER NOT NULL,
    great INTEGER NOT NULL,
    cool INTEGER NOT NULL,
    miss INTEGER NOT NULL,
    combo INTEGER NOT NULL,
    seconds INTEGER NOT NULL,
    completed INTEGER NOT NULL,
    played_ms INTEGER NOT NULL,
    PRIMARY KEY (account_id, id)
);
CREATE INDEX IF NOT EXISTS account_play_records_dates ON account_play_records(account_id, played_ms DESC, id);

CREATE TABLE IF NOT EXISTS account_settings (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    setting_key TEXT NOT NULL,
    value_json TEXT NOT NULL,
    revision INTEGER NOT NULL DEFAULT 1,
    PRIMARY KEY (account_id, setting_key)
);

CREATE TABLE IF NOT EXISTS account_match_results (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    match_id TEXT NOT NULL,
    played_ms INTEGER NOT NULL,
    mode TEXT NOT NULL,
    difficulty TEXT NOT NULL,
    score INTEGER NOT NULL,
    accuracy REAL NOT NULL,
    place INTEGER NOT NULL,
    players INTEGER NOT NULL,
    won INTEGER NOT NULL,
    completed INTEGER NOT NULL,
    combo INTEGER NOT NULL,
    seconds INTEGER NOT NULL,
    PRIMARY KEY (account_id, match_id)
);
CREATE INDEX IF NOT EXISTS account_match_results_dates ON account_match_results(account_id, played_ms DESC, match_id);
