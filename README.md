# Ad Agency Studio

Flutter (web-first) app for AI ad agencies, backed only by [TrailBase](https://trailbase.io)
and calling [OpenRouter](https://openrouter.ai) directly over HTTPS. There is no middleware:
all persistence, auth and role checks are TrailBase record APIs with SQL access rules.

## Roles

| Role | Can do |
|------|--------|
| Admin (TrailBase admin user) | Create agencies, enroll managers, set monthly fee / payment link, confirm payments |
| Manager | Enroll artists, campaigns + objectives + artist assignment, generate, view all usage/cost, social accounts, billing, OpenRouter key/credits |
| Artist | Generate in assigned campaigns, shared library, own usage/cost only, schedule posts |

## Layout

- `app/` – Flutter app (`trailbase` Dart client, OpenRouter text/image/video, calendar, dashboards)
- `backend/traildepot/` – TrailBase depot: `migrations/` (schema) and `config.textproto` (record APIs + access rules)
- `backend/scripts/gen_config.py` – regenerates `config.textproto` from the access-rule definitions
- `backend/scripts/dev_seed.py` – creates local dev users
- `backend/scripts/smoke_test.py` – end-to-end access-rule test against a running TrailBase
- `backend/scripts/mock_openrouter.py` – offline OpenRouter stand-in for UI testing

## Run locally

```bash
# 1. TrailBase (v0.38+); applies migrations and config from the depot.
cd backend && trail --depot traildepot run --address 127.0.0.1:4000 --dev
# 2. Dev users: admin@example.com (admin), manager@example.com, artist@example.com,
#    all with password devpassword123 (also resets admin@localhost to it)
TRAIL=$(which trail) python3 scripts/dev_seed.py
python3 scripts/smoke_test.py          # optional: verify access rules
# 3. Optional offline OpenRouter mock (any key starting with sk-or- works)
python3 scripts/mock_openrouter.py
# 4. Flutter web
cd ../app && flutter run -d web-server --web-port 8080 \
  --dart-define=TRAILBASE_URL=http://127.0.0.1:4000 \
  --dart-define=OPENROUTER_BASE=http://127.0.0.1:4010/api/v1   # omit to use real OpenRouter
```

## Known limits

- The agency's OpenRouter key is readable by all agency members (needed for direct calls). Use a key with a spend limit.
- OpenRouter has no credit-purchase API; "Buy credits" opens OpenRouter's checkout.
- Card fees use a payment link (e.g. Stripe Payment Link); an admin confirms payments in the app.
- Scheduled posts are published by a manager ("Publish due posts"). Facebook (text/photo/video) and TikTok (video) post directly; Instagram needs public media hosting.
- New self-registered accounts need email verification (configure SMTP in TrailBase); admins can create verified manager accounts in-app.
