-- Feedback timestamps are set by the server; a client-supplied `created` is replaced on insert.
DROP TRIGGER _feedback__author;
CREATE TRIGGER _feedback__author AFTER INSERT ON feedback BEGIN
  UPDATE feedback SET
    created = UNIXEPOCH(),
    author_email = COALESCE((SELECT email FROM members WHERE agency_id = NEW.agency_id AND user = NEW.user), ''),
    author_name = COALESCE((SELECT NULLIF(display_name, '') FROM members WHERE agency_id = NEW.agency_id AND user = NEW.user),
                           (SELECT email FROM members WHERE agency_id = NEW.agency_id AND user = NEW.user), '')
  WHERE id = NEW.id;
END;
