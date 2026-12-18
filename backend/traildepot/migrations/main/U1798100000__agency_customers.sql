-- OpenRouter keys belong to agencies only; there is no platform-wide fallback key.
DROP VIEW agency_openrouter_view;
ALTER TABLE platform_settings DROP COLUMN openrouter_key;

-- Placeholder key for every agency until its manager enters a real one in Settings.
UPDATE agencies SET openrouter_key = 'sk-or-v1-FAKE-KEY-REPLACE-ME'
  WHERE COALESCE(openrouter_key, '') = '';
CREATE TRIGGER _agencies__placeholder_openrouter_key AFTER INSERT ON agencies
  WHEN COALESCE(NEW.openrouter_key, '') = ''
BEGIN
  UPDATE agencies SET openrouter_key = 'sk-or-v1-FAKE-KEY-REPLACE-ME' WHERE id = NEW.id;
END;

-- Customers (brands) of an agency. Campaigns and social accounts belong to a customer.
CREATE TABLE customers (
  id         INTEGER PRIMARY KEY,
  agency_id  INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  name       TEXT NOT NULL CHECK(length(name) > 0),
  notes      TEXT NOT NULL DEFAULT '',
  created_by BLOB NOT NULL REFERENCES _user(id),
  created    INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE INDEX _customers__agency ON customers (agency_id);

ALTER TABLE campaigns ADD COLUMN customer_id INTEGER REFERENCES customers(id) ON DELETE CASCADE;
ALTER TABLE social_accounts ADD COLUMN customer_id INTEGER REFERENCES customers(id) ON DELETE CASCADE;
ALTER TABLE oauth_states ADD COLUMN customer_id INTEGER;

-- Existing campaigns and accounts move to a "General" customer of their agency.
INSERT INTO customers (agency_id, name, created_by)
  SELECT a.id, 'General', COALESCE(
    (SELECT user FROM members WHERE agency_id = a.id AND role = 'manager' ORDER BY id LIMIT 1),
    (SELECT created_by FROM campaigns WHERE agency_id = a.id LIMIT 1),
    (SELECT created_by FROM social_accounts WHERE agency_id = a.id LIMIT 1))
  FROM agencies a
  WHERE EXISTS(SELECT 1 FROM campaigns WHERE agency_id = a.id)
     OR EXISTS(SELECT 1 FROM social_accounts WHERE agency_id = a.id);
UPDATE campaigns SET customer_id =
  (SELECT id FROM customers WHERE customers.agency_id = campaigns.agency_id);
UPDATE social_accounts SET customer_id =
  (SELECT id FROM customers WHERE customers.agency_id = social_accounts.agency_id);

DROP VIEW social_accounts_view;
CREATE VIEW social_accounts_view AS
  SELECT id, agency_id, customer_id, platform, account_name, created FROM social_accounts;
