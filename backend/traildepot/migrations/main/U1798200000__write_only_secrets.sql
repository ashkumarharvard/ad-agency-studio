-- Secrets are write-only through the record APIs. Only the WASM handlers (direct SQL) read them;
-- the app reads these views, which expose a masked hint instead of the secret.
CREATE VIEW platform_settings_view AS
  SELECT id, public_url, facebook_app_id, tiktok_client_key, facebook_graph_base, tiktok_api_base, updated,
    CAST(CASE WHEN stripe_webhook_secret = '' THEN '' ELSE '••••' || substr(stripe_webhook_secret, -4) END
      AS TEXT) AS stripe_webhook_secret_hint,
    CAST(CASE WHEN facebook_app_secret = '' THEN '' ELSE '••••' || substr(facebook_app_secret, -4) END
      AS TEXT) AS facebook_app_secret_hint,
    CAST(CASE WHEN tiktok_client_secret = '' THEN '' ELSE '••••' || substr(tiktok_client_secret, -4) END
      AS TEXT) AS tiktok_client_secret_hint
  FROM platform_settings;

DROP VIEW social_accounts_view;
CREATE VIEW social_accounts_view AS
  SELECT id, agency_id, customer_id, platform, account_name, external_id, created,
    CAST(COALESCE(access_token, '') != '' AS INTEGER) AS token_saved
  FROM social_accounts;
