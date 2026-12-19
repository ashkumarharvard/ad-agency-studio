-- Star rating and comment from managers and artists to the platform admin, who alone can read it.
-- The author's name and email are copied from their membership by trigger, so they can't be spoofed.
CREATE TABLE feedback (
  id           INTEGER PRIMARY KEY,
  agency_id    INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  user         BLOB NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  author_name  TEXT NOT NULL DEFAULT '',
  author_email TEXT NOT NULL DEFAULT '',
  rating       INTEGER NOT NULL CHECK(rating BETWEEN 1 AND 5),
  comment      TEXT NOT NULL DEFAULT '',
  created      INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE INDEX _feedback__agency ON feedback (agency_id, created);

CREATE TRIGGER _feedback__author AFTER INSERT ON feedback BEGIN
  UPDATE feedback SET
    author_email = COALESCE((SELECT email FROM members WHERE agency_id = NEW.agency_id AND user = NEW.user), ''),
    author_name = COALESCE((SELECT NULLIF(display_name, '') FROM members WHERE agency_id = NEW.agency_id AND user = NEW.user),
                           (SELECT email FROM members WHERE agency_id = NEW.agency_id AND user = NEW.user), '')
  WHERE id = NEW.id;
END;
