-- A rolling per-account notification budget. Keep the event ledger independent
-- from notices so deleting a relationship, declining or blocking cannot reset it.
CREATE TABLE social_notice_budget (
    actor TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
    notice_id TEXT NOT NULL,
    created_ms INTEGER NOT NULL,
    PRIMARY KEY(actor,notice_id)
);
CREATE INDEX social_notice_budget_window ON social_notice_budget(actor,created_ms);
INSERT OR IGNORE INTO social_notice_budget(actor,notice_id,created_ms)
    SELECT actor,id,created_ms FROM social_notices
    WHERE created_ms > CAST(unixepoch('subsec')*1000 AS INTEGER)-60000;
CREATE TRIGGER social_notice_limit BEFORE INSERT ON social_notices
BEGIN
    SELECT CASE WHEN (SELECT COUNT(*) FROM social_notice_budget
        WHERE actor=NEW.actor AND created_ms>NEW.created_ms-60000)>=5
        THEN RAISE(ABORT,'SOCIAL_NOTICE_LIMIT') END;
END;
CREATE TRIGGER social_notice_budget_record AFTER INSERT ON social_notices
BEGIN
    DELETE FROM social_notice_budget
        WHERE actor=NEW.actor AND created_ms<=NEW.created_ms-60000;
    INSERT INTO social_notice_budget(actor,notice_id,created_ms)
        VALUES(NEW.actor,NEW.id,NEW.created_ms);
END;
