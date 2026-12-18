-- Platform-wide settings, a single row editable by platform admins only.
-- Read by the Rust WASM handlers in backend/guests/agency.
CREATE TABLE platform_settings (
  id                    INTEGER PRIMARY KEY CHECK(id = 1),
  -- Fallback OpenRouter key for agencies without their own key.
  openrouter_key        TEXT,
  -- Public HTTPS origin of this deployment, e.g. https://studio.example.com.
  public_url            TEXT NOT NULL DEFAULT '',
  stripe_webhook_secret TEXT NOT NULL DEFAULT '',
  facebook_app_id       TEXT NOT NULL DEFAULT '',
  facebook_app_secret   TEXT NOT NULL DEFAULT '',
  tiktok_client_key     TEXT NOT NULL DEFAULT '',
  tiktok_client_secret  TEXT NOT NULL DEFAULT '',
  facebook_graph_base   TEXT NOT NULL DEFAULT 'https://graph.facebook.com/v21.0',
  tiktok_api_base       TEXT NOT NULL DEFAULT 'https://open.tiktokapis.com',
  -- Signs public media URLs handed to Instagram.
  media_secret          TEXT NOT NULL DEFAULT (lower(hex(randomblob(32)))),
  updated               INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;

-- FAKE development key. Replace it in the app (Admin > Platform settings) or with:
--   UPDATE platform_settings SET openrouter_key = 'sk-or-v1-...' WHERE id = 1;
INSERT INTO platform_settings (id, openrouter_key) VALUES (1, 'sk-or-v1-FAKE-KEY-REPLACE-ME');

-- OpenRouter models approved by platform admins, per media type, for all agencies.
CREATE TABLE model_filters (
  id       INTEGER PRIMARY KEY,
  kind     TEXT NOT NULL CHECK(kind IN ('text', 'image', 'video')),
  model_id TEXT NOT NULL CHECK(length(model_id) > 0),
  created  INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE UNIQUE INDEX _model_filters__kind_model ON model_filters (kind, model_id);

INSERT INTO model_filters (kind, model_id) VALUES
  ('text', 'openai/gpt-4o-mini'),
  ('image', 'google/gemini-2.5-flash-image'),
  ('video', 'google/veo-3.1-fast');

-- Effective OpenRouter key per agency: the agency's own key, else the platform key.
CREATE VIEW agency_openrouter_view AS
  SELECT
    a.id AS id,
    CAST(COALESCE(NULLIF(a.openrouter_key, ''),
      (SELECT p.openrouter_key FROM platform_settings p WHERE p.id = 1), '') AS TEXT) AS openrouter_key,
    CAST(CASE WHEN COALESCE(a.openrouter_key, '') = '' THEN 'platform' ELSE 'agency' END AS TEXT)
      AS key_source
  FROM agencies a;

ALTER TABLE agencies ADD COLUMN stripe_customer_id TEXT;

-- 'generated' by OpenRouter or 'uploaded' by a user.
ALTER TABLE contents ADD COLUMN source TEXT NOT NULL DEFAULT 'generated'
  CHECK(source IN ('generated', 'uploaded'));

ALTER TABLE social_accounts ADD COLUMN refresh_token TEXT;
ALTER TABLE social_accounts ADD COLUMN token_expires INTEGER;

-- Pending OAuth "Connect account" flows. Only the WASM handlers use this table.
CREATE TABLE oauth_states (
  state     TEXT PRIMARY KEY,
  agency_id INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  user      BLOB NOT NULL REFERENCES _user(id),
  platform  TEXT NOT NULL,
  created   INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;

-- Schedules gain a 'publishing' state claimed by the publishing job.
CREATE TABLE schedules_new (
  id                INTEGER PRIMARY KEY,
  agency_id         INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  content_id        INTEGER NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  social_account_id INTEGER NOT NULL REFERENCES social_accounts(id) ON DELETE CASCADE,
  campaign_id       INTEGER REFERENCES campaigns(id) ON DELETE SET NULL,
  caption           TEXT NOT NULL DEFAULT '',
  scheduled_at      INTEGER NOT NULL,
  status            TEXT DEFAULT 'scheduled' NOT NULL
    CHECK(status IN ('scheduled', 'publishing', 'posted', 'failed', 'cancelled')),
  external_post_id  TEXT,
  error             TEXT,
  attempted_at      INTEGER,
  posted_at         INTEGER,
  created_by        BLOB NOT NULL REFERENCES _user(id),
  created           INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
INSERT INTO schedules_new (id, agency_id, content_id, social_account_id, campaign_id, caption,
    scheduled_at, status, external_post_id, error, created_by, created)
  SELECT id, agency_id, content_id, social_account_id, campaign_id, caption,
    scheduled_at, status, external_post_id, error, created_by, created FROM schedules;
DROP TABLE schedules;
ALTER TABLE schedules_new RENAME TO schedules;
CREATE INDEX _schedules__agency_time ON schedules (agency_id, scheduled_at);
CREATE INDEX _schedules__due ON schedules (status, scheduled_at);
