# Ad Agency Studio

Flutter (web-first) app for AI ad agencies, backed only by [TrailBase](https://trailbase.io)
and calling [OpenRouter](https://openrouter.ai) directly over HTTPS. There is no middleware:
all persistence, auth and role checks are TrailBase record APIs with SQL access rules.

## Roles

| Role | Can do |
|------|--------|
| Admin (TrailBase admin user) | Read-only **Overview** of every agency → customer → content, campaigns, posts and costs (app vs OpenRouter bill, by month/member/model, CSV) plus each agency's subscription and payments; no generating or uploading. Create agencies, enroll managers, set monthly fee / optional Stripe price per agency, confirm payments, approve OpenRouter models for all agencies, platform settings (Stripe, public URL) |
| Manager | Enroll artists, agency customers, campaigns per customer + objectives + artist assignment, generate, view all usage/cost and reconciliation, social accounts and OpenRouter key per customer, subscription (subscribe, cancel anytime), post **announcements** to the agency |
| Artist | Generate in assigned campaigns, shared library, own usage/cost only, schedule posts |

**Announcements:** the megaphone in the top bar shows the unread count and opens the messages dialog. New announcements reach every signed-in member of the agency (and the admin) live, without a page refresh, through a TrailBase record subscription (`enable_subscriptions` on the `announcements` API; the Dart SDK's `subscribeAll` streams server-sent events). Read state is per user (`announcement_reads`). Authors delete their own; the admin can **Clear all**.

## Layout

- `app/` – Flutter app (`trailbase` Dart client, OpenRouter text/image/video, calendar, dashboards)
- `backend/traildepot/` – TrailBase depot: `migrations/` (schema) and `config.textproto` (record APIs + access rules)
- `backend/guests/agency/` – Rust TrailBase handlers (WASM component): scheduled publishing job, generation reconciliation job, Stripe Checkout/Portal/cancel + webhook, Facebook/Instagram/TikTok "Connect account" OAuth, signed media links for Instagram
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
- **Video:** videos play through libmpv (`media_kit`). If the hardware decoder fails, libmpv decodes in software.
- **Links:** Connect account, Stripe and OpenRouter credit pages open in the system browser. After connecting an
  account, refresh **Social accounts** in the app.
- **CORS:** CORS doesn't apply to desktop apps, so OpenRouter and TrailBase calls work without browser restrictions.

### Updating a local install

The depot is the repo's `backend/traildepot`, so `git pull` already brings the new migrations and config.

```bash
pkill -f "trail --depot traildepot"           # or Ctrl+C in TrailBase's terminal
cd ~/ad-agency-studio && git pull               # your clone's path
make -C backend/guests/agency install           # rebuilds traildepot/wasm/agency.wasm (source ~/.cargo/env if cargo is missing)
cd backend && trail --depot traildepot run --address 127.0.0.1:4000 --dev --runtime-root-fs traildepot/uploads
# Output should include: Loaded component "traildepot/wasm/agency.wasm"
# In a second terminal:
cd ~/ad-agency-studio/app
flutter build linux --release --dart-define=TRAILBASE_URL=http://127.0.0.1:4000
./build/linux/x64/release/bundle/ad_agency_studio
```

## OpenRouter key and models

- **Customer keys:** every customer brings its own OpenRouter key, entered by a manager under
  **Customers → Edit**. Generations for a customer are billed by OpenRouter to that key, so each customer's
  OpenRouter bill matches what the agency charges it. There is no agency or platform key.
- **Model filter:** admins approve models per media type (text/image/video) on the **Models** page.
  The list applies to all agencies; the Generate dropdown shows only approved models for the selected type.
- **Save on confirm:** generated results are only stored in the library after **Save to library**.
  Usage and cost are recorded for every generation, saved or not, because OpenRouter bills them.

## Generate controls

- **Creative brief:** the customer's brand guidelines and the campaign's objective, audience, tone, key
  message, call to action and "avoid" list are added to every prompt. Generate shows the exact brief sent.
- **Text:** Creativity (temperature 0.2 / 0.7 / 1.0 / 1.3), Length (`max_tokens` 150 / 400 / 1000, plus
  1024 for reasoning models) and Format. **Image/video:** style, aspect ratio, resolution, quality, duration
  and audio, limited to what the selected model's OpenRouter catalog entry accepts.
- **Cost estimate:** text is an upper bound from the length cap; video uses the model's per-second SKUs;
  image uses the average of recent generations with that model.
- **Campaign budget:** managers can set an optional US dollar limit per campaign, for the whole campaign or
  per calendar month (UTC). Generate shows what is spent and left. TrailBase refuses a generation (403)
  whose estimate exceeds what is left, counting running generations at their estimate and finished ones
  at OpenRouter's billed cost (else the recorded cost). Models without an estimate can overrun once.
- **Attached photo:** a JPEG/PNG/WebP (10 MB max) from the device or the customer's Library is sent as a
  base64 data URL: `input_references` for image edits, `frame_images` (first frame) for video, and an
  `image_url` message part for text models with image input. Only the file name is stored with the result.
- Settings used are stored in the usage record's `request` and the content's `settings` column.

## Cost records and reconciliation

- **Outbox:** the app writes a `started` row in `usage_records` *before* calling OpenRouter, then completes it
  with tokens, cost and OpenRouter's generation id (or marks it `failed`). Saving content links the row in the
  same write (`contents.usage_id`). A failed write is retried; Save stays disabled until the cost is recorded.
- **Video jobs:** the job id is stored as soon as OpenRouter accepts it. If the app closes, **Generate →
  Unfinished videos** resumes the download; after 25 minutes the server job finishes the row itself.
- **Reconciliation job** (`reconcile-generations`, every minute): looks up each generation id at OpenRouter's
  `/generation` endpoint and stores its billed `total_cost` (`billed_cost`), which the app then shows. Text
  calls left `started` for 30 minutes are marked `interrupted`. Every 5 minutes it also stores each customer
  key's spend from `/key`.
- **Usage page:** each row shows a cost status: `verified` (matches OpenRouter's record), `checking`,
  `reported` (OpenRouter returned no generation id, as with some image models), `failed` or `interrupted`.
  Managers see a per-customer table of OpenRouter's bill vs the app's records this UTC month, and can export
  CSV. A difference means the key was used outside the app or a call was interrupted.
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
3. **Admin:** create agencies and enroll managers. Each manager adds customers (with each customer's
   OpenRouter key) and invites artists.

**Stripe (agency subscriptions, cancel anytime):**
1. In Stripe, create a product with a monthly recurring price and copy its `price_…` id. In
   **Settings → Billing → Customer portal**, enable cancellation, payment-method updates and invoice history.
2. In **Platform settings**, paste the Stripe secret key (or a restricted key with write access to Checkout
   Sessions, Customer Portal sessions and Subscriptions) and the price id. An agency can use a different price
   under **Admin → Edit agency**.
3. In Stripe → Developers → Webhooks, add endpoint `https://studio.example.com/api/agency/stripe/webhook`
   with events `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `invoice.paid`,
   `invoice.payment_failed`, `customer.subscription.created`, `customer.subscription.updated`,
   `customer.subscription.deleted`, and paste its signing secret (`whsec_…`) in **Platform settings**.

Managers then use **Billing**: *Subscribe* opens Stripe Checkout; *Cancel subscription* stops renewal at the
end of the paid month (access continues until then) and *Resume* undoes it; *Manage billing* opens the Stripe
Customer Portal for cards and invoices. Card data stays with Stripe.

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

**Email:** configure SMTP in the TrailBase admin UI (Settings → Email) so self-registered users can verify their address. Without SMTP, self sign-up fails; managers instead set a temporary password when inviting an artist on the Team page (or with the key button on a pending invitation). The artist chooses "Invited? Set up your account" and enters the email, the temporary password and a new password. The account can't join an agency until the temporary password is replaced.

### Updating the VM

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

### Finding errors

Error messages in the app show the HTTP status and the server's reason. For more detail:

- **Desktop app:** start it from a terminal (`./ad_agency_studio`); every error is also printed there.
- **TrailBase request log:** admin UI → **Logs** (`https://studio.example.com/_/admin/`) lists each request
  with its status, path and user. A `403` there means the server's access rules refused the request.
- **Server log:** `journalctl -u trailbase -f`.

A `403` with no reason, or a `405`, on **Create login** (Team page) means the server runs handlers older than the app.
Update the server: [Updating a local install](#updating-a-local-install) or [Updating the VM](#updating-the-vm).

## Secrets

All configuration, including API keys, is entered in the app and stored in TrailBase:

| Secret | Entered by | Who can read it back |
|--------|-----------|----------------------|
| Customer OpenRouter key | Manager (**Customers**) | Members of that customer's agency, via `customer_keys_view` (generation runs on their device); the UI shows only `sk-or-…1234` |
| Stripe secret key | Admin (**Platform settings**) | Nobody through the API; the Rust handlers only |
| Stripe webhook secret | Admin (**Platform settings**) | Nobody through the API; the Rust handlers only |
| Meta app secret, TikTok client secret (per customer) | Manager (**Customers**) | Nobody through the API; the Rust handlers only |
| Social account access/refresh tokens | Manager (**Social accounts** or Connect) | Nobody through the API; the Rust handlers only |

Write-only secrets have no read access rule: the app reads `platform_settings_view`,
`customers_view` and `social_accounts_view`, which show only a masked hint (`••••1234`) or a `token_saved` flag. Leaving a
secret field empty keeps the saved value. SQLite is not encrypted at rest, so protect the depot with file
permissions and encrypted backups as above.

## Known limits

- A customer's OpenRouter key is readable by members of its agency, because generation calls OpenRouter
  from their device (TrailBase handlers stop after 20 s, too short for image/video). Use keys with spend limits.
- Instagram only accepts JPEG photos: PNG/WebP/GIF images are converted to JPEG (transparency on white) when
  Instagram fetches them; the stored original is unchanged.
- OpenRouter has no credit-purchase API; "Buy credits" opens OpenRouter's checkout.
- Subscription state comes from Stripe webhooks; admins can still mark payments paid manually.
- TikTok accepts video posts only; Instagram accepts images and videos (reels), not text-only posts.
- New self-registered accounts need email verification (configure SMTP in TrailBase). Without it, admins create verified manager accounts in-app and managers create artist logins with a temporary password on the Team page. Those logins are only created for emails with a pending invitation that have no account yet; existing accounts are never changed.
