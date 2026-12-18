-- Each agency customer brings its own Meta and TikTok developer apps. Existing customers inherit
-- the former platform-wide apps so connected accounts keep refreshing.
ALTER TABLE customers ADD COLUMN facebook_app_id TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN facebook_app_secret TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN tiktok_client_key TEXT NOT NULL DEFAULT '';
ALTER TABLE customers ADD COLUMN tiktok_client_secret TEXT NOT NULL DEFAULT '';

UPDATE customers SET
  facebook_app_id = COALESCE((SELECT facebook_app_id FROM platform_settings WHERE id = 1), ''),
  facebook_app_secret = COALESCE((SELECT facebook_app_secret FROM platform_settings WHERE id = 1), ''),
  tiktok_client_key = COALESCE((SELECT tiktok_client_key FROM platform_settings WHERE id = 1), ''),
  tiktok_client_secret = COALESCE((SELECT tiktok_client_secret FROM platform_settings WHERE id = 1), '');

DROP VIEW platform_settings_view;
ALTER TABLE platform_settings DROP COLUMN facebook_app_id;
ALTER TABLE platform_settings DROP COLUMN facebook_app_secret;
ALTER TABLE platform_settings DROP COLUMN tiktok_client_key;
ALTER TABLE platform_settings DROP COLUMN tiktok_client_secret;

-- App secrets are write-only through the record APIs; the app reads masked hints from these views.
CREATE VIEW platform_settings_view AS
  SELECT id, public_url, facebook_graph_base, tiktok_api_base, updated,
    CAST(CASE WHEN stripe_webhook_secret = '' THEN '' ELSE '••••' || substr(stripe_webhook_secret, -4) END
      AS TEXT) AS stripe_webhook_secret_hint
  FROM platform_settings;

CREATE VIEW customers_view AS
  SELECT id, agency_id, name, notes, created_by, created, facebook_app_id, tiktok_client_key,
    CAST(CASE WHEN facebook_app_secret = '' THEN '' ELSE '••••' || substr(facebook_app_secret, -4) END
      AS TEXT) AS facebook_app_secret_hint,
    CAST(CASE WHEN tiktok_client_secret = '' THEN '' ELSE '••••' || substr(tiktok_client_secret, -4) END
      AS TEXT) AS tiktok_client_secret_hint
  FROM customers;
