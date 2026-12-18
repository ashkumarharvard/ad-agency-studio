-- Agencies (customers of the service). Created by platform admins.
CREATE TABLE agencies (
  id                  INTEGER PRIMARY KEY,
  name                TEXT NOT NULL CHECK(length(name) > 0),
  -- OpenRouter API key used by the agency's members for content generation.
  openrouter_key      TEXT,
  default_text_model  TEXT,
  default_image_model TEXT,
  default_video_model TEXT,
  monthly_fee         REAL DEFAULT 99.0 NOT NULL,
  -- Stripe (or other provider) hosted payment link used for monthly fees.
  payment_link        TEXT,
  subscription_status TEXT DEFAULT 'trial' NOT NULL
    CHECK(subscription_status IN ('trial', 'active', 'past_due', 'cancelled')),
  paid_until          INTEGER,
  created             INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;

-- Pending enrollments. Admins invite managers, managers invite artists.
CREATE TABLE invites (
  id          INTEGER PRIMARY KEY,
  agency_id   INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  email       TEXT NOT NULL COLLATE NOCASE CHECK(is_email(email)),
  role        TEXT NOT NULL CHECK(role IN ('manager', 'artist')),
  invited_by  BLOB NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  accepted    INTEGER DEFAULT 0 NOT NULL,
  created     INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE UNIQUE INDEX _invites__agency_email ON invites (agency_id, email);

CREATE TABLE members (
  id          INTEGER PRIMARY KEY,
  agency_id   INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  user        BLOB NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  role        TEXT NOT NULL CHECK(role IN ('manager', 'artist')),
  email       TEXT NOT NULL COLLATE NOCASE,
  display_name TEXT,
  created     INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE UNIQUE INDEX _members__agency_user ON members (agency_id, user);
CREATE INDEX _members__user ON members (user);

CREATE TRIGGER _members__accept_invite AFTER INSERT ON members FOR EACH ROW
  BEGIN
    UPDATE invites SET accepted = 1
      WHERE agency_id = NEW.agency_id AND email = NEW.email;
  END;

-- Read-only view letting a signed-in user discover their own account flags.
CREATE VIEW me_view AS
  SELECT id, CAST(email AS TEXT) AS email, CAST(admin AS INTEGER) AS admin FROM _user;

CREATE TABLE campaigns (
  id          INTEGER PRIMARY KEY,
  agency_id   INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  name        TEXT NOT NULL CHECK(length(name) > 0),
  objective   TEXT NOT NULL DEFAULT '',
  start_date  INTEGER,
  end_date    INTEGER,
  status      TEXT DEFAULT 'active' NOT NULL CHECK(status IN ('draft', 'active', 'completed')),
  created_by  BLOB NOT NULL REFERENCES _user(id),
  created     INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;

CREATE TABLE campaign_artists (
  id          INTEGER PRIMARY KEY,
  agency_id   INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  campaign_id INTEGER NOT NULL REFERENCES campaigns(id) ON DELETE CASCADE,
  user        BLOB NOT NULL REFERENCES _user(id) ON DELETE CASCADE,
  created     INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE UNIQUE INDEX _campaign_artists__unique ON campaign_artists (campaign_id, user);

-- Generated content, shared with everyone in the agency.
CREATE TABLE contents (
  id           INTEGER PRIMARY KEY,
  agency_id    INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  campaign_id  INTEGER REFERENCES campaigns(id) ON DELETE SET NULL,
  user         BLOB NOT NULL REFERENCES _user(id),
  author_email TEXT NOT NULL DEFAULT '',
  kind         TEXT NOT NULL CHECK(kind IN ('text', 'image', 'video')),
  model        TEXT NOT NULL,
  prompt       TEXT NOT NULL,
  -- Prompt actually sent, including campaign context.
  full_prompt  TEXT NOT NULL DEFAULT '',
  text_output  TEXT,
  file         TEXT CHECK(jsonschema('std.FileUpload', file)),
  status       TEXT DEFAULT 'completed' NOT NULL CHECK(status IN ('pending', 'completed', 'failed')),
  error        TEXT,
  created      INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE INDEX _contents__agency ON contents (agency_id, created);

-- Token and cost accounting. Visible to the generating user and agency managers only.
CREATE TABLE usage_records (
  id                INTEGER PRIMARY KEY,
  agency_id         INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  content_id        INTEGER REFERENCES contents(id) ON DELETE SET NULL,
  campaign_id       INTEGER REFERENCES campaigns(id) ON DELETE SET NULL,
  user              BLOB NOT NULL REFERENCES _user(id),
  user_email        TEXT NOT NULL DEFAULT '',
  kind              TEXT NOT NULL CHECK(kind IN ('text', 'image', 'video')),
  model             TEXT NOT NULL,
  prompt_tokens     INTEGER DEFAULT 0 NOT NULL,
  completion_tokens INTEGER DEFAULT 0 NOT NULL,
  total_tokens      INTEGER DEFAULT 0 NOT NULL,
  cost              REAL DEFAULT 0 NOT NULL,
  generation_id     TEXT,
  created           INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE INDEX _usage_records__agency ON usage_records (agency_id, created);

-- Social media credentials per agency. Only managers can read tokens.
CREATE TABLE social_accounts (
  id            INTEGER PRIMARY KEY,
  agency_id     INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  platform      TEXT NOT NULL CHECK(platform IN ('facebook', 'instagram', 'tiktok')),
  account_name  TEXT NOT NULL,
  -- Facebook page id / Instagram business account id / TikTok open_id.
  external_id   TEXT,
  access_token  TEXT,
  created_by    BLOB NOT NULL REFERENCES _user(id),
  created       INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;

CREATE VIEW social_accounts_view AS
  SELECT id, agency_id, platform, account_name, created FROM social_accounts;

-- Posting calendar.
CREATE TABLE schedules (
  id                INTEGER PRIMARY KEY,
  agency_id         INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  content_id        INTEGER NOT NULL REFERENCES contents(id) ON DELETE CASCADE,
  social_account_id INTEGER NOT NULL REFERENCES social_accounts(id) ON DELETE CASCADE,
  campaign_id       INTEGER REFERENCES campaigns(id) ON DELETE SET NULL,
  caption           TEXT NOT NULL DEFAULT '',
  scheduled_at      INTEGER NOT NULL,
  status            TEXT DEFAULT 'scheduled' NOT NULL
    CHECK(status IN ('scheduled', 'posted', 'failed', 'cancelled')),
  external_post_id  TEXT,
  error             TEXT,
  created_by        BLOB NOT NULL REFERENCES _user(id),
  created           INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
CREATE INDEX _schedules__agency_time ON schedules (agency_id, scheduled_at);

-- Monthly service fee payments. Visible to agency managers and platform admins.
CREATE TABLE payments (
  id           INTEGER PRIMARY KEY,
  agency_id    INTEGER NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  amount       REAL NOT NULL,
  period       TEXT NOT NULL,
  status       TEXT DEFAULT 'pending' NOT NULL CHECK(status IN ('pending', 'paid', 'failed')),
  reference    TEXT,
  created_by   BLOB NOT NULL REFERENCES _user(id),
  created      INTEGER DEFAULT (UNIXEPOCH()) NOT NULL
) STRICT;
