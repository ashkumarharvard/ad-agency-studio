# Ad Agency Studio

Flutter (web-first) app for AI ad agencies, backed only by [TrailBase](https://trailbase.io)
and calling [OpenRouter](https://openrouter.ai) directly over HTTPS. There is no middleware:
all persistence, auth and role checks are TrailBase record APIs with SQL access rules.

## Roles

| Role | Can do |
|------|--------|
| Admin (TrailBase admin user) | Create agencies, enroll managers, set monthly fee / payment link, confirm payments, approve OpenRouter models for all agencies, platform settings (Stripe, public URL) |
| Manager | Enroll artists, agency customers, campaigns per customer + objectives + artist assignment, generate, view all usage/cost, social accounts per customer, billing, the agency's own OpenRouter key/credits |
| Artist | Generate in assigned campaigns, shared library, own usage/cost only, schedule posts |

## Layout

- `app/` – Flutter app (`trailbase` Dart client, OpenRouter text/image/video, calendar, dashboards)
- `backend/traildepot/` – TrailBase depot: `migrations/` (schema) and `config.textproto` (record APIs + access rules)
- `backend/guests/agency/` – Rust TrailBase handlers (WASM component): scheduled publishing job, Stripe webhook, Facebook/Instagram/TikTok "Connect account" OAuth, signed media links for Instagram
- `backend/scripts/gen_config.py` – regenerates `config.textproto` from the access-rule definitions
- `backend/scripts/dev_seed.py` – creates local dev users
- `backend/scripts/smoke_test.py` – end-to-end access-rule test against a running TrailBase
- `backend/scripts/mock_openrouter.py` – offline OpenRouter stand-in for UI testing
- `backend/scripts/mock_social.py` + `handler_checks.py` – Facebook/TikTok stand-in and handler tests (`smoke_test.py --handlers`)

## Run locally

```bash
# 1. Build the Rust handlers into traildepot/wasm/ (needs rustup target add wasm32-wasip2)
make -C backend/guests/agency install
# 2. TrailBase (v0.38+); applies migrations and config from the depot and loads the handlers.
cd backend && mkdir -p traildepot/uploads
trail --depot traildepot run --address 127.0.0.1:4000 --dev --runtime-root-fs traildepot/uploads
# 3. Dev users: admin@example.com (admin), manager@example.com, artist@example.com,
#    all with password devpassword123 (also resets admin@localhost to it)
TRAIL=$(which trail) python3 scripts/dev_seed.py
python3 scripts/smoke_test.py          # optional: verify access rules (fresh depot)
# python3 scripts/mock_social.py & python3 scripts/smoke_test.py --handlers   # also test handlers
# 4. Optional offline OpenRouter mock (any key starting with sk-or- works)
python3 scripts/mock_openrouter.py
# 5. Flutter web
cd ../app && flutter run -d web-server --web-port 8080 \
  --dart-define=TRAILBASE_URL=http://127.0.0.1:4000 \
  --dart-define=OPENROUTER_BASE=http://127.0.0.1:4010/api/v1   # omit to use real OpenRouter
```

## Linux desktop app

The same Flutter code also builds as a native Linux (GTK) app that talks to the same TrailBase server.

```bash
# Build machine (Ubuntu/Debian): toolchain plus libmpv for video playback
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev
cd app && flutter build linux --release --dart-define=TRAILBASE_URL=https://studio.example.com
# Output: app/build/linux/x64/release/bundle/ (run ./ad_agency_studio; ship the whole folder)
```

- **Run it:** desktops running the app need GTK 3 and libmpv (`sudo apt-get install -y libgtk-3-0 libmpv2`).
- **Downloads:** Library downloads are saved to `~/Downloads`.
- **Video:** videos play through libmpv (`video_player_media_kit`).
- **Links:** Connect account, Stripe and OpenRouter credit pages open in the system browser. After connecting an
  account, refresh **Social accounts** in the app.
- **CORS:** CORS doesn't apply to desktop apps, so OpenRouter and TrailBase calls work without browser restrictions.

## OpenRouter key and models

- **Agency keys:** every agency uses its own OpenRouter key; there is no shared platform key.
- **Fake key:** each agency starts with the placeholder `sk-or-v1-FAKE-KEY-REPLACE-ME` in
  `agencies.openrouter_key` (migration `U1798100000__agency_customers.sql`). The agency's manager replaces it in
  **Settings**, or with SQL:
  `sqlite3 traildepot/data/main.db "UPDATE agencies SET openrouter_key='sk-or-v1-…' WHERE id=<agency id>"`.
- **Model filter:** admins approve models per media type (text/image/video) on the **Models** page.
  The list applies to all agencies; the Generate dropdown shows only approved models for the selected type.
- **Save on confirm:** generated results are only stored in the library after **Save to library**.
  Usage and cost are recorded for every generation, saved or not, because OpenRouter bills them.
- **Uploads:** **Library → Upload** adds your own text, image or video (up to 100 MB).

## Agency customers

Managers add the agency's customers (brands) under **Customers**. Each campaign and each social account
belongs to one customer, and content from a campaign can only be scheduled to that customer's accounts.

## Deploy to a remote Linux VM

Example layout: Ubuntu 24.04 x86_64, a DNS name (below `studio.example.com`) pointing at the VM,
ports 80 and 443 open. TrailBase serves the API, the handlers and the Flutter web build from one
origin; Caddy only terminates HTTPS in front of it.

### 1. Install tools (on the VM, or build steps 2–3 on any machine and copy the outputs)

```bash
sudo apt-get update && sudo apt-get install -y git curl unzip xz-utils build-essential sqlite3
# TrailBase
curl -fsSL -o /tmp/trail.zip \
  https://github.com/trailbaseio/trailbase/releases/download/v0.38.0/trailbase_v0.38.0_x86_64_linux.zip
sudo unzip -o /tmp/trail.zip trail -d /usr/local/bin && sudo chmod +x /usr/local/bin/trail
trail --version
# Rust (for the handlers)
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
source ~/.cargo/env && rustup target add wasm32-wasip2
# Flutter (for the web app)
git clone https://github.com/flutter/flutter.git -b stable ~/flutter && export PATH=$HOME/flutter/bin:$PATH
flutter --version
```

### 2. Get the code and create the depot

```bash
sudo mkdir -p /srv/ad-agency && sudo chown $USER /srv/ad-agency
git clone https://github.com/ashkumarharvard/ad-agency-studio.git ~/ad-agency-studio
cd ~/ad-agency-studio
cp -r backend/traildepot /srv/ad-agency/traildepot       # migrations + config.textproto
mkdir -p /srv/ad-agency/traildepot/uploads
```

### 3. Build and install the TrailBase handlers

```bash
make -C backend/guests/agency install TRAILDEPOT=/srv/ad-agency/traildepot
ls /srv/ad-agency/traildepot/wasm/agency.wasm            # TrailBase loads every *.wasm in this folder
```

### 4. Build the Flutter web app

```bash
cd app
flutter build web --release --dart-define=TRAILBASE_URL=https://studio.example.com
rm -rf /srv/ad-agency/web && cp -r build/web /srv/ad-agency/web
cd ..
```

### 5. Run TrailBase as a service

`/etc/systemd/system/trailbase.service`:

```ini
[Unit]
Description=TrailBase (Ad Agency Studio)
After=network-online.target

[Service]
User=YOUR_USER
WorkingDirectory=/srv/ad-agency
ExecStart=/usr/local/bin/trail --depot /srv/ad-agency/traildepot run \
  --address 127.0.0.1:4000 \
  --public-dir /srv/ad-agency/web --spa \
  --runtime-root-fs /srv/ad-agency/traildepot/uploads
Restart=on-failure

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload && sudo systemctl enable --now trailbase
journalctl -u trailbase -f     # look for: Loaded component ".../wasm/agency.wasm" and "Listening on"
```

The database holds API keys and tokens, so only the service user may read the depot:

```bash
chmod 700 /srv/ad-agency/traildepot
chmod 600 /srv/ad-agency/traildepot/data/*.db*
```

The first start applies all migrations. `--runtime-root-fs` lets the handlers read uploaded media
(needed for Facebook, Instagram and TikTok posting). Do not use `--dev` in production.

### 6. HTTPS with Caddy

```bash
sudo apt-get install -y caddy      # Ubuntu 24.04; other distros: https://caddyserver.com/docs/install
echo 'studio.example.com {
  reverse_proxy 127.0.0.1:4000
}' | sudo tee /etc/caddy/Caddyfile
sudo systemctl reload caddy
curl https://studio.example.com/api/agency/health      # {"ok":true,...}
```

### 7. Create the platform admin

```bash
trail --depot /srv/ad-agency/traildepot user change-password admin@localhost 'A-strong-password'
```

Sign in to `https://studio.example.com` as `admin@localhost` (it is a TrailBase admin, so it gets the
**Admin**, **Models** and **Platform settings** pages). To use another email, create it in the TrailBase
admin UI (`https://studio.example.com/_/admin/`) and tick *admin*.

### 8. Configure the platform (in the app, as admin)

1. **Platform settings:** set *Public URL* to `https://studio.example.com`.
2. **Models:** approve the text, image and video models agencies may use.
3. **Admin:** create agencies and enroll managers. Each manager replaces the fake OpenRouter key in
   **Settings**, adds customers, and invites artists.

**Stripe (monthly fees):**
1. Create a recurring Stripe Payment Link per agency and paste it in **Admin → Edit agency → Card payment link**.
   The app adds `client_reference_id=agency-<id>-<yyyy-mm>` so payments map to the agency.
2. In Stripe → Developers → Webhooks, add endpoint `https://studio.example.com/api/agency/stripe/webhook`
   with events `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `invoice.paid`,
   `invoice.payment_failed`, `customer.subscription.deleted`.
3. Paste the endpoint's signing secret (`whsec_…`) in **Platform settings**. Paid checkouts then mark the
   payment paid and keep the agency active; an hourly job marks lapsed agencies `past_due`.

Each agency customer brings its own Meta and TikTok developer apps, so the steps below are done per
customer, and every customer's app registers the same redirect URIs.

**Meta (Facebook + Instagram):**
1. Create a Meta app (Business type) with *Facebook Login for Business*; add redirect URI
   `https://studio.example.com/api/agency/oauth/facebook/callback`.
2. Request permissions `pages_show_list, pages_manage_posts, pages_read_engagement, business_management,
   instagram_basic, instagram_content_publish` (needs Meta app review for other users' pages).
3. The manager pastes the app ID and secret into the customer on the **Customers** page, then picks the customer in **Social accounts** and use
   **Connect Facebook & Instagram**; every Page they manage and its linked Instagram business account are added to that customer.

**TikTok:**
1. Create a TikTok developer app with *Login Kit* and *Content Posting API*; redirect URI
   `https://studio.example.com/api/agency/oauth/tiktok/callback`; scopes `user.info.basic, video.publish, video.upload`.
2. The manager pastes the client key and secret into the customer on the **Customers** page, then picks the customer in
   **Social accounts** and uses **Connect TikTok**.
   Until TikTok audits the app, posts are limited to private visibility.

**Scheduled posting:** the `publish-due-posts` job runs every minute inside TrailBase and publishes due
calendar items; "Publish now" queues an item for the next run. Instagram fetches media from a signed
`https://studio.example.com/api/agency/media/...` URL, so the public URL must be reachable from the internet.

**Email:** configure SMTP in the TrailBase admin UI (Settings → Email) so self-registered users can verify their address.

### Updating

```bash
cd ~/ad-agency-studio && git pull
cp backend/traildepot/migrations/main/* /srv/ad-agency/traildepot/migrations/main/
cp backend/traildepot/config.textproto /srv/ad-agency/traildepot/
make -C backend/guests/agency install TRAILDEPOT=/srv/ad-agency/traildepot
(cd app && flutter build web --release --dart-define=TRAILBASE_URL=https://studio.example.com) \
  && rm -rf /srv/ad-agency/web && cp -r app/build/web /srv/ad-agency/web
sudo systemctl restart trailbase
```

Back up `/srv/ad-agency/traildepot/data` and `/srv/ad-agency/traildepot/uploads` (or use TrailBase's `backups/`).
Backups contain the secrets, so encrypt them (e.g. `gpg --symmetric` or an encrypted bucket).

## Secrets

All configuration, including API keys, is entered in the app and stored in TrailBase:

| Secret | Entered by | Who can read it back |
|--------|-----------|----------------------|
| Agency OpenRouter key | Manager (**Settings**) | Members of that agency (generation runs in their browser) |
| Stripe webhook secret | Admin (**Platform settings**) | Nobody through the API; the Rust handlers only |
| Meta app secret, TikTok client secret (per customer) | Manager (**Customers**) | Nobody through the API; the Rust handlers only |
| Social account access/refresh tokens | Manager (**Social accounts** or Connect) | Nobody through the API; the Rust handlers only |

Write-only secrets have no read access rule: the app reads `platform_settings_view`,
`customers_view` and `social_accounts_view`, which show only a masked hint (`••••1234`) or a `token_saved` flag. Leaving a
secret field empty keeps the saved value. SQLite is not encrypted at rest, so protect the depot with file
permissions and encrypted backups as above.

## Known limits

- An agency's OpenRouter key is readable by all its members, because generation calls OpenRouter
  from the browser (TrailBase handlers stop after 20 s, too short for image/video). Use keys with spend limits.
- OpenRouter has no credit-purchase API; "Buy credits" opens OpenRouter's checkout.
- Card fees use a Stripe Payment Link confirmed by the Stripe webhook; admins can still mark payments paid manually.
- TikTok accepts video posts only; Instagram accepts images and videos (reels), not text-only posts.
- New self-registered accounts need email verification (configure SMTP in TrailBase); admins can create verified manager accounts in-app.
