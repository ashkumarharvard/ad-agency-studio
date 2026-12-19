-- Announcements without an agency are platform-wide, posted by the admin to everyone.
CREATE TABLE announcements_new (
  id           INTEGER PRIMARY KEY,
  agency_id    INTEGER REFERENCES agencies(id) ON DELETE CASCADE,
  author       BLOB NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  author_email TEXT NOT NULL DEFAULT '',
  title        TEXT NOT NULL CHECK(length(trim(title)) BETWEEN 1 AND 200),
  body         TEXT NOT NULL DEFAULT '' CHECK(length(body) <= 5000),
  created      INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
INSERT INTO announcements_new SELECT id, agency_id, author, author_email, title, body, created FROM announcements;
DROP TABLE announcements;
ALTER TABLE announcements_new RENAME TO announcements;
CREATE INDEX _announcements__agency ON announcements (agency_id, created);
