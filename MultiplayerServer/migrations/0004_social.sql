-- Social relationships are keyed by immutable account IDs.
CREATE TABLE social_links (
  a TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  b TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  requester TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  state TEXT NOT NULL CHECK(state IN ('pending','accepted')),
  updated_ms INTEGER NOT NULL,
  CHECK(a<b AND requester IN (a,b)),
  PRIMARY KEY(a,b)
);
CREATE INDEX social_links_b ON social_links(b,state);
CREATE TABLE social_blocks (
  owner TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  target TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  CHECK(owner<>target), PRIMARY KEY(owner,target)
);
CREATE INDEX social_blocks_target ON social_blocks(target,owner);
CREATE TABLE social_presence (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  last_seen_ms INTEGER NOT NULL,
  playing INTEGER NOT NULL CHECK(playing IN (0,1))
);
CREATE TABLE social_notices (
  id TEXT PRIMARY KEY NOT NULL,
  recipient TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  actor TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('request','accepted','invite')),
  state TEXT NOT NULL CHECK(state IN ('pending','accepted','dismissed','expired')),
  created_ms INTEGER NOT NULL,
  read_ms INTEGER,
  room_code TEXT,
  room_instance TEXT,
  expires_ms INTEGER
);
CREATE INDEX social_notices_recipient ON social_notices(recipient,created_ms DESC);
CREATE INDEX social_notices_pair ON social_notices(actor,recipient,kind,state);
CREATE TABLE social_reports (
  reporter TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  target TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  reason TEXT NOT NULL CHECK(reason IN ('name','avatar','harassment','other')),
  created_ms INTEGER NOT NULL,
  PRIMARY KEY(reporter,target,reason),
  CHECK(reporter<>target)
);
CREATE TRIGGER social_request_notice AFTER INSERT ON social_links
WHEN NEW.state='pending' BEGIN
  INSERT INTO social_notices(id,recipient,actor,kind,state,created_ms)
  VALUES(lower(hex(randomblob(16))),CASE WHEN NEW.requester=NEW.a THEN NEW.b ELSE NEW.a END,
    NEW.requester,'request','pending',NEW.updated_ms);
END;
CREATE TRIGGER social_accept_notice AFTER UPDATE OF state ON social_links
WHEN OLD.state='pending' AND NEW.state='accepted' BEGIN
  UPDATE social_notices SET state='accepted',read_ms=COALESCE(read_ms,NEW.updated_ms)
    WHERE actor=NEW.requester AND recipient=CASE WHEN NEW.requester=NEW.a THEN NEW.b ELSE NEW.a END
      AND kind='request' AND state='pending';
  INSERT INTO social_notices(id,recipient,actor,kind,state,created_ms)
    VALUES(lower(hex(randomblob(16))),NEW.requester,CASE WHEN NEW.requester=NEW.a THEN NEW.b ELSE NEW.a END,
      'accepted','accepted',NEW.updated_ms);
END;
CREATE TRIGGER social_remove_notice AFTER DELETE ON social_links BEGIN
  UPDATE social_notices SET state='dismissed',read_ms=COALESCE(read_ms,OLD.updated_ms)
  WHERE ((actor=OLD.a AND recipient=OLD.b) OR (actor=OLD.b AND recipient=OLD.a))
    AND state='pending';
END;
