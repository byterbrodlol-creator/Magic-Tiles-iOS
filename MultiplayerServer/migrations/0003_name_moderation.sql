ALTER TABLE accounts ADD COLUMN username_rename_required INTEGER NOT NULL DEFAULT 0
    CHECK (username_rename_required IN (0, 1));
ALTER TABLE accounts ADD COLUMN nickname_rename_required INTEGER NOT NULL DEFAULT 0
    CHECK (nickname_rename_required IN (0, 1));

CREATE TABLE account_name_reviews (
    account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    field TEXT NOT NULL CHECK (field IN ('username', 'nickname')),
    candidate TEXT NOT NULL,
    dictionary_version TEXT NOT NULL,
    PRIMARY KEY (account_id, field)
);
