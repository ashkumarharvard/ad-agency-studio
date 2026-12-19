-- Generation outbox: the app writes a 'started' usage row before calling OpenRouter and completes
-- it afterwards, so a closed tab or failed write never loses a billed generation. A TrailBase job
-- finishes abandoned video jobs and checks each cost against OpenRouter's own generation record.
ALTER TABLE usage_records ADD COLUMN status TEXT NOT NULL DEFAULT 'succeeded'
  CHECK(status IN ('started', 'succeeded', 'failed', 'interrupted'));
ALTER TABLE usage_records ADD COLUMN customer_id INTEGER REFERENCES customers(id) ON DELETE SET NULL;
ALTER TABLE usage_records ADD COLUMN prompt TEXT NOT NULL DEFAULT '';
-- JSON of the content record to save (prompt, full prompt, campaign), used to resume video jobs.
ALTER TABLE usage_records ADD COLUMN request TEXT;
-- OpenRouter video job id; set once the job is submitted.
ALTER TABLE usage_records ADD COLUMN job_id TEXT;
ALTER TABLE usage_records ADD COLUMN error TEXT;
-- OpenRouter's billed total_cost for generation_id, filled in by the reconciliation job.
ALTER TABLE usage_records ADD COLUMN billed_cost REAL;
ALTER TABLE usage_records ADD COLUMN verified_at INTEGER;
ALTER TABLE usage_records ADD COLUMN check_attempts INTEGER NOT NULL DEFAULT 0;
-- Set when the author discards an unsaved resumable result.
ALTER TABLE usage_records ADD COLUMN dismissed INTEGER NOT NULL DEFAULT 0;
ALTER TABLE usage_records ADD COLUMN updated INTEGER;

UPDATE usage_records SET customer_id = COALESCE(
  (SELECT customer_id FROM contents WHERE id = usage_records.content_id),
  (SELECT customer_id FROM campaigns WHERE id = usage_records.campaign_id));

CREATE INDEX _usage_records__status ON usage_records (status, verified_at);

CREATE TRIGGER _usage_records__touch AFTER UPDATE ON usage_records FOR EACH ROW
  WHEN NEW.updated IS OLD.updated
  BEGIN
    UPDATE usage_records SET updated = unixepoch() WHERE id = NEW.id;
  END;

-- Saving content links its usage row in the same write.
ALTER TABLE contents ADD COLUMN usage_id INTEGER REFERENCES usage_records(id) ON DELETE SET NULL;
CREATE TRIGGER _contents__link_usage AFTER INSERT ON contents FOR EACH ROW
  WHEN NEW.usage_id IS NOT NULL
  BEGIN
    UPDATE usage_records SET content_id = NEW.id WHERE id = NEW.usage_id AND content_id IS NULL;
  END;

-- Each customer brings its own OpenRouter key, so OpenRouter bills each customer separately.
-- Agency members read it through customer_keys_view (the app calls OpenRouter directly);
-- customers_view shows only a masked hint plus OpenRouter's spend snapshot for the key.
ALTER TABLE customers ADD COLUMN openrouter_key TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN openrouter_usage_month REAL;
ALTER TABLE customers ADD COLUMN openrouter_usage_total REAL;
ALTER TABLE customers ADD COLUMN openrouter_limit REAL;
ALTER TABLE customers ADD COLUMN openrouter_limit_remaining REAL;
ALTER TABLE customers ADD COLUMN openrouter_checked_at INTEGER;
ALTER TABLE customers ADD COLUMN openrouter_check_error TEXT;

-- A new key restarts the spend snapshot.
CREATE TRIGGER _customers__openrouter_key_changed AFTER UPDATE OF openrouter_key ON customers
  FOR EACH ROW WHEN NEW.openrouter_key IS NOT OLD.openrouter_key
  BEGIN
    UPDATE customers SET openrouter_usage_month = NULL, openrouter_usage_total = NULL,
      openrouter_limit = NULL, openrouter_limit_remaining = NULL, openrouter_checked_at = NULL,
      openrouter_check_error = NULL WHERE id = NEW.id;
  END;

CREATE VIEW customer_keys_view AS
  SELECT id, agency_id, openrouter_key FROM customers;

DROP VIEW customers_view;
CREATE VIEW customers_view AS
  SELECT id, agency_id, name, notes, created_by, created, facebook_app_id, tiktok_client_key,
    CAST(CASE WHEN facebook_app_secret = '' THEN '' ELSE '••••' || substr(facebook_app_secret, -4) END
      AS TEXT) AS facebook_app_secret_hint,
    CAST(CASE WHEN tiktok_client_secret = '' THEN '' ELSE '••••' || substr(tiktok_client_secret, -4) END
      AS TEXT) AS tiktok_client_secret_hint,
    CAST(CASE WHEN openrouter_key = '' THEN '' ELSE 'sk-or-…' || substr(openrouter_key, -4) END
      AS TEXT) AS openrouter_key_hint,
    openrouter_usage_month, openrouter_usage_total, openrouter_limit, openrouter_limit_remaining,
    openrouter_checked_at, openrouter_check_error
  FROM customers;

-- The agency-wide key is replaced by the customer keys.
DROP TRIGGER IF EXISTS _agencies__placeholder_openrouter_key;
ALTER TABLE agencies DROP COLUMN openrouter_key;

-- Stripe subscriptions created by the platform (Checkout + Customer Portal, cancel anytime).
ALTER TABLE agencies ADD COLUMN stripe_subscription_id TEXT;
ALTER TABLE agencies ADD COLUMN cancel_at_period_end INTEGER NOT NULL DEFAULT 0;
-- Optional per-agency Stripe price; defaults to platform_settings.stripe_price_id.
ALTER TABLE agencies ADD COLUMN stripe_price_id TEXT;

ALTER TABLE platform_settings ADD COLUMN stripe_secret_key TEXT NOT NULL DEFAULT '';
ALTER TABLE platform_settings ADD COLUMN stripe_price_id TEXT NOT NULL DEFAULT '';
ALTER TABLE platform_settings ADD COLUMN stripe_api_base TEXT NOT NULL DEFAULT 'https://api.stripe.com';
ALTER TABLE platform_settings ADD COLUMN openrouter_api_base TEXT NOT NULL DEFAULT 'https://openrouter.ai/api/v1';

DROP VIEW platform_settings_view;
CREATE VIEW platform_settings_view AS
  SELECT id, public_url, facebook_graph_base, tiktok_api_base, stripe_price_id, stripe_api_base,
    openrouter_api_base, updated,
    CAST(CASE WHEN stripe_webhook_secret = '' THEN '' ELSE '••••' || substr(stripe_webhook_secret, -4) END
      AS TEXT) AS stripe_webhook_secret_hint,
    CAST(CASE WHEN stripe_secret_key = '' THEN '' ELSE '••••' || substr(stripe_secret_key, -4) END
      AS TEXT) AS stripe_secret_key_hint
  FROM platform_settings;
