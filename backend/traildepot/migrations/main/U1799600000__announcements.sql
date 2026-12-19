-- Agency announcements, posted by managers and pushed live to members over record subscriptions.
CREATE TABLE announcements (
  id           INTEGER PRIMARY KEY,
  agency_id    INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  author       BLOB NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  author_email TEXT NOT NULL DEFAULT '',
  title        TEXT NOT NULL CHECK(length(trim(title)) BETWEEN 1 AND 200),
  body         TEXT NOT NULL DEFAULT '' CHECK(length(body) <= 5000),
  created      INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE INDEX _announcements__agency ON announcements (agency_id, created);

-- Each user's read marker: announcements created after `seen_until` are unread.
CREATE TABLE announcement_reads (
  id         INTEGER PRIMARY KEY,
  user       BLOB NOT NULL UNIQUE REFERENCES _user(id) ON DELETE CASCADE,
  seen_until INTEGER NOT NULL DEFAULT 0
) STRICT;
