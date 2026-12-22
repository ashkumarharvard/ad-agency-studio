-- Optional per-campaign spending limit set by managers, for the whole campaign or per calendar
-- month (UTC). A generation may start only if its estimated cost fits what is left.
ALTER TABLE campaigns ADD COLUMN budget_usd REAL CHECK(budget_usd IS NULL OR budget_usd >= 0);
ALTER TABLE campaigns ADD COLUMN budget_period TEXT NOT NULL DEFAULT 'total'
  CHECK(budget_period IN ('total', 'monthly'));
-- The app's cost estimate, held against the budget while the generation runs.
ALTER TABLE usage_records ADD COLUMN estimated_cost REAL
  CHECK(estimated_cost IS NULL OR estimated_cost >= 0);

-- Spend counts OpenRouter's billed cost when known, else the recorded cost; running
-- generations count at least their estimate.
CREATE VIEW campaign_spend_view AS
  SELECT c.id, c.agency_id, c.budget_usd, c.budget_period,
    CAST(COALESCE((SELECT SUM(CASE WHEN u.status = 'started'
        THEN MAX(COALESCE(u.estimated_cost, 0), u.cost)
        ELSE COALESCE(u.billed_cost, u.cost) END)
      FROM usage_records u WHERE u.campaign_id = c.id
        AND (c.budget_period = 'total' OR u.created >= unixepoch('now', 'start of month'))), 0)
      AS REAL) AS spent_usd
  FROM campaigns c;
