-- Editing a library item after approval sends its unpublished artist posts back for review.
CREATE TRIGGER _contents__reapprove AFTER UPDATE ON contents
  WHEN NEW.text_output IS NOT OLD.text_output OR NEW.file IS NOT OLD.file
BEGIN
  UPDATE schedules SET approval = 'pending'
    WHERE content_id = NEW.id AND approval = 'approved'
      AND status IN ('scheduled', 'failed', 'cancelled')
      AND NOT EXISTS(SELECT 1 FROM members WHERE agency_id = schedules.agency_id
                     AND user = schedules.created_by AND role = 'manager');
END;
