-- Artist posts scheduled before approvals existed still need a manager's review.
UPDATE schedules SET approval = 'pending'
  WHERE status IN ('scheduled', 'failed') AND approval = 'approved' AND reviewed_by IS NULL
    AND NOT EXISTS(SELECT 1 FROM members WHERE agency_id = schedules.agency_id
                   AND user = schedules.created_by AND role = 'manager');
