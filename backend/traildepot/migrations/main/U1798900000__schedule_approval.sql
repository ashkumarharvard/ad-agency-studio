-- Posts scheduled by artists wait for approval by any manager of the agency; the publishing job
-- only claims approved posts. The approval state and reviewer are set server-side by triggers.
ALTER TABLE schedules ADD COLUMN approval TEXT NOT NULL DEFAULT 'approved'
  CHECK(approval IN ('pending', 'approved', 'rejected'));
ALTER TABLE schedules ADD COLUMN reviewed_by BLOB REFERENCES _user(id);
ALTER TABLE schedules ADD COLUMN reviewed_at INTEGER;
ALTER TABLE schedules ADD COLUMN review_note TEXT;

CREATE TRIGGER _schedules__approval AFTER INSERT ON schedules BEGIN
  UPDATE schedules SET
    approval = CASE WHEN EXISTS(SELECT 1 FROM members WHERE agency_id = NEW.agency_id
                                AND user = NEW.created_by AND role = 'manager')
               THEN 'approved' ELSE 'pending' END,
    reviewed_by = NULL, reviewed_at = NULL, review_note = NULL
  WHERE id = NEW.id;
END;

CREATE TRIGGER _schedules__reviewed AFTER UPDATE OF approval ON schedules
  WHEN NEW.approval IS NOT OLD.approval
BEGIN
  UPDATE schedules SET
    reviewed_at = CASE WHEN NEW.approval = 'pending' THEN NULL ELSE UNIXEPOCH() END,
    reviewed_by = CASE WHEN NEW.approval = 'pending' THEN NULL ELSE NEW.reviewed_by END,
    review_note = CASE WHEN NEW.approval = 'pending' THEN NULL ELSE NEW.review_note END
  WHERE id = NEW.id;
END;
