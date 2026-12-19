-- Creative brief added as context to every generation, and the settings used for each result.
ALTER TABLE campaigns ADD COLUMN audience TEXT NOT NULL DEFAULT '';
ALTER TABLE campaigns ADD COLUMN tone TEXT NOT NULL DEFAULT '';
ALTER TABLE campaigns ADD COLUMN key_message TEXT NOT NULL DEFAULT '';
ALTER TABLE campaigns ADD COLUMN call_to_action TEXT NOT NULL DEFAULT '';
ALTER TABLE campaigns ADD COLUMN avoid TEXT NOT NULL DEFAULT '';

ALTER TABLE customers ADD COLUMN brand_guidelines TEXT NOT NULL DEFAULT '';

ALTER TABLE contents ADD COLUMN settings TEXT;

DROP VIEW customers_view;
CREATE VIEW customers_view AS
  SELECT id, agency_id, name, notes, brand_guidelines, created_by, created, facebook_app_id, tiktok_client_key,
    CAST(CASE WHEN facebook_app_secret = '' THEN '' ELSE '••••' || substr(facebook_app_secret, -4) END
      AS TEXT) AS facebook_app_secret_hint,
    CAST(CASE WHEN tiktok_client_secret = '' THEN '' ELSE '••••' || substr(tiktok_client_secret, -4) END
      AS TEXT) AS tiktok_client_secret_hint,
    CAST(CASE WHEN openrouter_key = '' THEN '' ELSE 'sk-or-…' || substr(openrouter_key, -4) END
      AS TEXT) AS openrouter_key_hint,
    openrouter_usage_month, openrouter_usage_total, openrouter_limit, openrouter_limit_remaining,
    openrouter_checked_at, openrouter_check_error
  FROM customers;
