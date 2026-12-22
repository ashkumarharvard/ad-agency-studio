#!/usr/bin/env python3
"""Exercises the record API access rules end to end against a seeded dev server."""
import base64
import http.client
import json
import sys
import threading
import time
import urllib.parse
import urllib.error
import urllib.request

ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
PNG_1X1 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
BASE = ARGS[0] if ARGS else "http://127.0.0.1:4000"
PW = "devpassword123"
failures = []


def call(method, path, body=None, tok=None):
    req = urllib.request.Request(BASE + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None)
    req.add_header("content-type", "application/json")
    if tok:
        req.add_header("authorization", f"Bearer {tok['auth_token']}")
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read().decode(errors="replace")
            return r.status, (json.loads(raw) if raw.startswith(("{", "[")) else raw)
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


def listen(api, tok, seconds=3):
    """Collects record-subscription (SSE) events for `seconds` in the background."""
    events = []
    u = urllib.parse.urlparse(BASE)

    def run():
        conn = http.client.HTTPConnection(u.hostname, u.port, timeout=seconds)
        conn.request("GET", f"/api/records/v1/{api}/subscribe/*",
                     headers={"authorization": f"Bearer {tok['auth_token']}"})
        r = conn.getresponse()
        events.append(r.status)
        buf = ""
        try:
            while True:
                line = r.fp.readline().decode()
                if not line:
                    break
                if line.startswith("data:"):
                    buf += line[5:].strip()
                elif line.strip() == "" and buf:
                    events.append(json.loads(buf))
                    buf = ""
        except OSError:
            pass

    t = threading.Thread(target=run, daemon=True)
    t.start()
    time.sleep(0.5)
    return t, events


def login(email):
    s, t = call("POST", "/api/auth/v1/login", {"email": email, "password": PW})
    assert s == 200, (email, s, t)
    payload = t["auth_token"].split(".")[1]
    t["sub"] = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))["sub"]
    return t


def expect(name, status, ok):
    good = (200 <= status < 300) == ok
    print(("PASS" if good else "FAIL"), name, status)
    if not good:
        failures.append(name)


def create(api, rec, tok):
    s, b = call("POST", f"/api/records/v1/{api}", rec, tok)
    return s, (b["ids"][0] if isinstance(b, dict) and b.get("ids") else b)


def count(api, tok, q=""):
    s, b = call("GET", f"/api/records/v1/{api}?{q}", None, tok)
    return len(b["records"]) if s == 200 else -1


admin, mgr, art = login("admin@example.com"), login("manager@example.com"), login("artist@example.com")

s, me = call("GET", "/api/records/v1/me", None, admin)
expect("me returns own row with admin flag", s if me["records"][0]["admin"] == 1 and len(me["records"]) == 1 else 500, True)
s, agency = create("agencies", {"name": "Acme Ads"}, admin)
expect("admin creates agency", s, True)
expect("manager cannot create agency", create("agencies", {"name": "X"}, mgr)[0], False)
expect("manager cannot invite manager before membership", create("invites", {"agency_id": int(agency), "email": "artist@example.com", "role": "artist", "invited_by": mgr["sub"]}, mgr)[0], False)
expect("admin invites manager", create("invites", {"agency_id": int(agency), "email": "manager@example.com", "role": "manager", "invited_by": admin["sub"]}, admin)[0], True)
expect("artist cannot self-enroll without invite", create("members", {"agency_id": int(agency), "user": art["sub"], "role": "artist", "email": "artist@example.com"}, art)[0], False)
expect("manager sees own invite", 200 if count("invites", mgr) == 1 else 500, True)
expect("manager accepts invite", create("members", {"agency_id": int(agency), "user": mgr["sub"], "role": "manager", "email": "manager@example.com"}, mgr)[0], True)
expect("manager invites artist", create("invites", {"agency_id": int(agency), "email": "artist@example.com", "role": "artist", "invited_by": mgr["sub"]}, mgr)[0], True)
expect("artist cannot claim manager role", create("members", {"agency_id": int(agency), "user": art["sub"], "role": "manager", "email": "artist@example.com"}, art)[0], False)
expect("artist accepts invite", create("members", {"agency_id": int(agency), "user": art["sub"], "role": "artist", "email": "artist@example.com"}, art)[0], True)
expect("manager cannot mark subscription active", call("PATCH", f"/api/records/v1/agencies/{agency}", {"subscription_status": "active"}, mgr)[0], False)
expect("artist cannot update agency", call("PATCH", f"/api/records/v1/agencies/{agency}", {"name": "Hacked"}, art)[0], False)
s, cust = create("customers", {"agency_id": int(agency), "name": "Acme", "created_by": mgr["sub"]}, mgr)
expect("manager creates customer", s, True)
expect("manager sets customer OpenRouter key", call("PATCH", f"/api/records/v1/customers/{cust}", {"openrouter_key": "sk-or-test"}, mgr)[0], True)
expect("manager cannot fake OpenRouter spend", call("PATCH", f"/api/records/v1/customers/{cust}", {"openrouter_usage_month": 0}, mgr)[0], False)
expect("artist cannot create customer", create("customers", {"agency_id": int(agency), "name": "Nope", "created_by": art["sub"]}, art)[0], False)
expect("artist sees customers", 200 if count("customers_view", art) == 1 else 500, True)
expect("campaign needs a customer", create("campaigns", {"agency_id": int(agency), "name": "Orphan", "created_by": mgr["sub"]}, mgr)[0], False)
s, camp = create("campaigns", {"agency_id": int(agency), "customer_id": int(cust), "name": "Spring", "objective": "Launch", "created_by": mgr["sub"]}, mgr)
expect("manager creates campaign", s, True)
expect("artist cannot create campaign", create("campaigns", {"agency_id": int(agency), "customer_id": int(cust), "name": "Nope", "created_by": art["sub"]}, art)[0], False)
expect("artist cannot post to unassigned campaign", create("contents", {"agency_id": int(agency), "campaign_id": int(camp), "user": art["sub"], "kind": "text", "model": "m", "prompt": "p"}, art)[0], False)
expect("manager assigns artist", create("campaign_artists", {"agency_id": int(agency), "campaign_id": int(camp), "user": art["sub"]}, mgr)[0], True)
s, content = create("contents", {"agency_id": int(agency), "campaign_id": int(camp), "user": art["sub"], "kind": "image", "model": "m", "prompt": "p", "file": {"filename": "a.png", "content_type": "image/png", "data": PNG_1X1}}, art)
expect("artist creates content with file in assigned campaign", s, True)
# --- Generation outbox: a 'started' usage row is written before OpenRouter is called ---
start = {"agency_id": int(agency), "customer_id": int(cust), "campaign_id": int(camp), "user": art["sub"], "kind": "image", "model": "m", "prompt": "p", "status": "started"}
expect("usage cannot start completed", create("usage_records", {**start, "status": "succeeded", "cost": 0.01}, art)[0], False)
expect("usage cannot start with a cost", create("usage_records", {**start, "cost": 0.01}, art)[0], False)
expect("usage needs a customer", create("usage_records", {**start, "customer_id": None}, art)[0], False)
expect("usage campaign must belong to its customer", create("usage_records", {**start, "customer_id": 999999}, art)[0], False)
s, u0 = create("usage_records", start, art)
expect("artist starts generation", s, True)
expect("artist completes generation", call("PATCH", f"/api/records/v1/usage_records/{u0}", {"status": "succeeded", "total_tokens": 10, "cost": 0.01, "generation_id": "gen-smoke-1"}, art)[0], True)
expect("completed cost is final", call("PATCH", f"/api/records/v1/usage_records/{u0}", {"cost": 0}, art)[0], False)
expect("artist cannot mark cost verified", call("PATCH", f"/api/records/v1/usage_records/{u0}", {"billed_cost": 0}, art)[0], False)
expect("artist cannot reopen generation", call("PATCH", f"/api/records/v1/usage_records/{u0}", {"status": "started"}, art)[0], False)
s, m0 = create("usage_records", {**start, "user": mgr["sub"], "kind": "text"}, mgr)
expect("manager starts generation", s, True)
expect("artist cannot log usage as manager", create("usage_records", {**start, "user": mgr["sub"]}, art)[0], False)
expect("artist sees only own usage", 200 if count("usage_records", art) == 1 else 500, True)
expect("manager sees all usage", 200 if count("usage_records", mgr) == 2 else 500, True)
expect("manager sees shared content", 200 if count("contents", mgr) == 1 else 500, True)
s, _ = call("GET", f"/api/records/v1/contents/{content}/file/file", None, mgr)
expect("manager downloads artist file", s, True)
expect("social account needs a customer", create("social_accounts", {"agency_id": int(agency), "platform": "facebook", "account_name": "No customer", "created_by": mgr["sub"]}, mgr)[0], False)
s, social = create("social_accounts", {"agency_id": int(agency), "customer_id": int(cust), "platform": "facebook", "account_name": "Acme Page", "access_token": "tok", "created_by": mgr["sub"]}, mgr)
expect("manager enrolls social account", s, True)
expect("artist cannot enroll social account", create("social_accounts", {"agency_id": int(agency), "customer_id": int(cust), "platform": "tiktok", "account_name": "x", "created_by": art["sub"]}, art)[0], False)
expect("artist cannot read social tokens", 200 if count("social_accounts", art) <= 0 else 500, True)
expect("manager cannot read social tokens", 200 if count("social_accounts", mgr) == -1 else 500, True)
expect("artist sees social account names", 200 if count("social_accounts_view", art) == 1 else 500, True)
s, v = call("GET", "/api/records/v1/social_accounts_view", None, mgr)
expect("account view hides tokens", 200 if s == 200 and v["records"][0]["token_saved"] == 1 and "access_token" not in v["records"][0] else 500, True)
expect("manager replaces token without reading it", call("PATCH", f"/api/records/v1/social_accounts/{social}", {"access_token": "tok2"}, mgr)[0], True)
expect("artist schedules post", create("schedules", {"agency_id": int(agency), "content_id": int(content), "social_account_id": int(social), "scheduled_at": 1900000000, "created_by": art["sub"]}, art)[0], True)
expect("manager sets customer's Meta/TikTok apps", call("PATCH", f"/api/records/v1/customers/{cust}", {"facebook_app_id": "fb-app", "facebook_app_secret": "fb-secret-1234", "tiktok_client_key": "tt-key", "tiktok_client_secret": "tt-secret-5678"}, mgr)[0], True)
expect("artist cannot change customer apps", call("PATCH", f"/api/records/v1/customers/{cust}", {"facebook_app_secret": "x"}, art)[0], False)
expect("raw customers are unreadable", 200 if count("customers", mgr) == -1 else 500, True)
s, cv = call("GET", f"/api/records/v1/customers_view/{cust}", None, art)
expect("customer view masks app secrets", 200 if s == 200 and cv["facebook_app_id"] == "fb-app" and cv["facebook_app_secret_hint"] == "••••1234" and cv["tiktok_client_secret_hint"] == "••••5678" and "facebook_app_secret" not in cv and "tiktok_client_secret" not in cv else 500, True)
expect("manager sets agency contact", call("PATCH", f"/api/records/v1/agencies/{agency}", {"contact_name": "Pat", "contact_email": "pat@agency.test", "contact_phone": "+1 555 0100"}, mgr)[0], True)
expect("manager sets customer contact", call("PATCH", f"/api/records/v1/customers/{cust}", {"contact_name": "Ann", "contact_email": "ann@acme.test", "contact_phone": "+1 555 0101"}, mgr)[0], True)
s, cc = call("GET", f"/api/records/v1/customer_contacts_view/{cust}", None, mgr)
expect("manager reads customer contact", 200 if s == 200 and cc["contact_phone"] == "+1 555 0101" else 500, True)
expect("artist cannot read customer contacts", 200 if count("customer_contacts_view", art) <= 0 else 500, True)
expect("customer view omits contacts", 200 if "contact_email" not in call("GET", f"/api/records/v1/customers_view/{cust}", None, art)[1] else 500, True)
expect("manager sets brand guidelines", call("PATCH", f"/api/records/v1/customers/{cust}", {"brand_guidelines": "Never use red"}, mgr)[0], True)
expect("artist reads brand guidelines", 200 if call("GET", f"/api/records/v1/customers_view/{cust}", None, art)[1].get("brand_guidelines") == "Never use red" else 500, True)
expect("manager sets campaign brief", call("PATCH", f"/api/records/v1/campaigns/{camp}", {"audience": "Students", "tone": "Playful", "key_message": "Save", "call_to_action": "Buy", "avoid": "Slang"}, mgr)[0], True)
expect("artist cannot change campaign brief", call("PATCH", f"/api/records/v1/campaigns/{camp}", {"tone": "Grim"}, art)[0], False)
expect("artist reads campaign brief", 200 if call("GET", f"/api/records/v1/campaigns/{camp}", None, art)[1].get("audience") == "Students" else 500, True)
s, cust2 = create("customers", {"agency_id": int(agency), "name": "Globex", "created_by": mgr["sub"]}, mgr)
s, social2 = create("social_accounts", {"agency_id": int(agency), "customer_id": int(cust2), "platform": "facebook", "account_name": "Globex Page", "access_token": "tok", "created_by": mgr["sub"]}, mgr)
expect("campaign content cannot go to another customer's account", create("schedules", {"agency_id": int(agency), "content_id": int(content), "social_account_id": int(social2), "scheduled_at": 1900000000, "created_by": art["sub"]}, art)[0], False)
expect("manager records payment", create("payments", {"agency_id": int(agency), "amount": 99.0, "period": "2026-12", "created_by": mgr["sub"]}, mgr)[0], True)
expect("manager cannot self-mark paid", create("payments", {"agency_id": int(agency), "amount": 99.0, "period": "2027-01", "status": "paid", "created_by": mgr["sub"]}, mgr)[0], False)
expect("artist cannot see payments", 200 if count("payments", art) == 0 else 500, True)
s, other = create("agencies", {"name": "Other Co"}, admin)
expect("manager cannot see other agency", 200 if count("agencies", mgr) == 1 else 500, True)
expect("admin sees all agencies", 200 if count("agencies", admin) == 2 else 500, True)

# --- Platform settings, model filters and agency OpenRouter keys ---
expect("manager cannot read platform settings", 200 if count("platform_settings_view", mgr) <= 0 else 500, True)
expect("admin cannot read platform secrets", 200 if count("platform_settings", admin) == -1 else 500, True)
expect("admin cannot set media secret", call("PATCH", "/api/records/v1/platform_settings/1", {"media_secret": "x"}, admin)[0], False)
expect("manager cannot update platform settings", call("PATCH", "/api/records/v1/platform_settings/1", {"public_url": "https://evil"}, mgr)[0], False)
s, ps = call("GET", "/api/records/v1/platform_settings_view/1", None, admin)
expect("platform settings hold no OpenRouter key", 200 if s == 200 and "openrouter_key" not in ps else 500, True)
expect("artist reads approved models", 200 if count("model_filters", art) == 17 else 500, True)
expect("artist cannot approve models", create("model_filters", {"kind": "text", "model_id": "x/y"}, art)[0], False)
s, mf = create("model_filters", {"kind": "text", "model_id": "anthropic/claude-3.5-haiku"}, admin)
expect("admin approves model", s, True)
expect("duplicate approval rejected", create("model_filters", {"kind": "text", "model_id": "anthropic/claude-3.5-haiku"}, admin)[0], False)
expect("admin removes model", call("DELETE", f"/api/records/v1/model_filters/{mf}", None, admin)[0], True)
s, k = call("GET", f"/api/records/v1/customer_keys_view/{cust}", None, art)
expect("artist gets the customer's key", 200 if s == 200 and k["openrouter_key"] == "sk-or-test" else 500, True)
s, k = call("GET", f"/api/records/v1/customers_view/{cust}", None, art)
expect("customer list shows only a key hint", 200 if s == 200 and "openrouter_key" not in k and k["openrouter_key_hint"].endswith("test") else 500, True)
s, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
expect("agency has no OpenRouter key", 200 if s == 200 and "openrouter_key" not in a else 500, True)
expect("outsider cannot read customer key", call("GET", f"/api/records/v1/customer_keys_view/{cust}", None, admin)[0], False)

# --- Save-on-confirm: usage first, content linked later ---
s, u = create("usage_records", {**start, "campaign_id": None, "kind": "text"}, art)
expect("artist records unsaved generation usage", s, True)
call("PATCH", f"/api/records/v1/usage_records/{u}", {"status": "succeeded", "total_tokens": 3, "cost": 0.001}, art)
expect("content needs a customer", create("contents", {"agency_id": int(agency), "user": art["sub"], "kind": "text", "model": "m", "prompt": "p", "text_output": "x"}, art)[0], False)
expect("content needs this agency's customer", create("contents", {"agency_id": int(agency), "customer_id": 999999, "user": art["sub"], "kind": "text", "model": "m", "prompt": "p", "text_output": "x"}, art)[0], False)
expect("campaign content takes its customer", 200 if call("GET", f"/api/records/v1/contents/{content}", None, art)[1]["customer_id"] == int(cust) else 500, True)
expect("cannot save with someone else's usage", create("contents", {"agency_id": int(agency), "customer_id": int(cust), "user": mgr["sub"], "kind": "text", "model": "m", "prompt": "p", "text_output": "x", "usage_id": int(u)}, mgr)[0], False)
s, saved = create("contents", {"agency_id": int(agency), "customer_id": int(cust), "user": art["sub"], "kind": "text", "model": "m", "prompt": "p", "text_output": "Hello", "usage_id": int(u)}, art)
expect("saving content links its usage in the same write", 200 if s == 200 and call("GET", f"/api/records/v1/usage_records/{u}", None, art)[1]["content_id"] == int(saved) else 500, True)
expect("artist cannot relink usage", call("PATCH", f"/api/records/v1/usage_records/{u}", {"content_id": int(content)}, art)[0], False)
expect("artist cannot change recorded cost", call("PATCH", f"/api/records/v1/usage_records/{u}", {"cost": 0}, art)[0], False)
expect("manager cannot edit artist usage", call("PATCH", f"/api/records/v1/usage_records/{u}", {"dismissed": 1}, mgr)[0], False)
expect("artist dismisses a finished generation", call("PATCH", f"/api/records/v1/usage_records/{u0}", {"dismissed": 1}, art)[0], True)
s, up = create("contents", {"agency_id": int(agency), "customer_id": int(cust), "user": art["sub"], "kind": "text", "source": "uploaded", "model": "upload", "prompt": "My copy", "text_output": "Custom text"}, art)
expect("artist uploads custom content", s, True)
expect("invalid source rejected", create("contents", {"agency_id": int(agency), "customer_id": int(cust), "user": art["sub"], "kind": "text", "source": "x", "model": "upload", "prompt": "p"}, art)[0], False)

# --- Campaign budgets: managers cap spend; a generation starts only if its estimate fits ---
s, bc = create("campaigns", {"agency_id": int(agency), "customer_id": int(cust), "name": "Budgeted", "objective": "o", "created_by": mgr["sub"], "budget_usd": 1.0}, mgr)
expect("manager creates campaign with budget", s, True)
expect("budget cannot be negative", call("PATCH", f"/api/records/v1/campaigns/{bc}", {"budget_usd": -1}, mgr)[0], False)
expect("artist cannot change budget", call("PATCH", f"/api/records/v1/campaigns/{bc}", {"budget_usd": 100}, art)[0], False)
bstart = {**start, "campaign_id": int(bc)}
expect("unassigned artist cannot start a campaign generation", create("usage_records", {**bstart, "estimated_cost": 0.6}, art)[0], False)
create("campaign_artists", {"agency_id": int(agency), "campaign_id": int(bc), "user": art["sub"]}, mgr)


def spent(tok):
    s, b = call("GET", f"/api/records/v1/campaign_spend_view/{bc}", None, tok)
    return round(b["spent_usd"], 6) if s == 200 else None


s, b1 = create("usage_records", {**bstart, "estimated_cost": 0.6}, art)
expect("generation within budget starts", s, True)
expect("running generation holds its estimate", 200 if spent(art) == 0.6 else 500, True)
expect("generation over the remaining budget is refused", create("usage_records", {**bstart, "estimated_cost": 0.6}, art)[0], False)
expect("estimate cannot be negative", create("usage_records", {**bstart, "estimated_cost": -1}, art)[0], False)
expect("estimate is fixed once started", call("PATCH", f"/api/records/v1/usage_records/{b1}", {"estimated_cost": 0}, art)[0], False)
call("PATCH", f"/api/records/v1/usage_records/{b1}", {"status": "succeeded", "cost": 0.3}, art)
expect("finished generation counts its cost", 200 if spent(art) == 0.3 else 500, True)
s, b2 = create("usage_records", {**bstart, "estimated_cost": 0.6}, art)
expect("budget freed by a cheaper result is usable", s, True)
call("PATCH", f"/api/records/v1/usage_records/{b2}", {"status": "succeeded", "cost": 0.75}, art)
expect("spent budget refuses even unestimated generations", create("usage_records", bstart, art)[0], False)
expect("other campaigns are unaffected", create("usage_records", {**start, "estimated_cost": 5}, art)[0], True)
expect("manager raises budget", call("PATCH", f"/api/records/v1/campaigns/{bc}", {"budget_usd": 5}, mgr)[0], True)
expect("raised budget allows generation again", create("usage_records", bstart, art)[0], True)
expect("manager removes budget", call("PATCH", f"/api/records/v1/campaigns/{bc}", {"budget_usd": None}, mgr)[0], True)
expect("campaign without budget is unlimited", create("usage_records", {**bstart, "estimated_cost": 500}, art)[0], True)

# --- Schedules: users cannot fake publishing results ---
s, sched = call("GET", "/api/records/v1/schedules", None, art)
sid = sched["records"][0]["id"]
# The platform admin sees every agency's posts and content, but creates none of it.
expect("admin reads agency posts", 200 if count("schedules", admin, f"filter[agency_id]={agency}") >= 1 else 500, True)
expect("admin reads social account names", 200 if count("social_accounts_view", admin, f"filter[agency_id]={agency}") >= 1 else 500, True)
expect("admin reads agency usage", 200 if count("usage_records", admin, f"filter[agency_id]={agency}") >= 1 else 500, True)
expect("admin cannot create content", create("contents", {"agency_id": int(agency), "customer_id": int(cust), "user": admin["sub"], "kind": "text", "model": "m", "prompt": "p", "text_output": "x"}, admin)[0], False)
expect("admin cannot create usage", create("usage_records", {"agency_id": int(agency), "customer_id": int(cust), "user": admin["sub"], "kind": "text", "model": "m", "status": "started"}, admin)[0], False)
expect("admin cannot edit content", call("PATCH", f"/api/records/v1/contents/{content}", {"prompt": "x"}, admin)[0], False)
expect("admin cannot delete content", call("DELETE", f"/api/records/v1/contents/{content}", None, admin)[0], False)
expect("artist cannot create a posted schedule", create("schedules", {"agency_id": int(agency), "content_id": int(content), "social_account_id": int(social), "scheduled_at": 1900000000, "created_by": art["sub"], "status": "posted", "external_post_id": "fake"}, art)[0], False)
expect("artist cannot mark post as posted", call("PATCH", f"/api/records/v1/schedules/{sid}", {"status": "posted"}, art)[0], False)
expect("artist cannot set external post id", call("PATCH", f"/api/records/v1/schedules/{sid}", {"external_post_id": "x"}, art)[0], False)
expect("artist reschedules post", call("PATCH", f"/api/records/v1/schedules/{sid}", {"scheduled_at": 1900000100}, art)[0], True)

# --- Schedules: artist posts need a manager's approval ---
s, aid = create("schedules", {"agency_id": int(agency), "content_id": int(content), "social_account_id": int(social), "scheduled_at": 1900000000, "created_by": art["sub"], "approval": "approved"}, art)
expect("artist schedule starts pending", 200 if call("GET", f"/api/records/v1/schedules/{aid}", None, art)[1]["approval"] == "pending" else 500, True)
expect("artist cannot approve own post", call("PATCH", f"/api/records/v1/schedules/{aid}", {"approval": "approved", "reviewed_by": art["sub"]}, art)[0], False)
expect("manager cannot approve as someone else", call("PATCH", f"/api/records/v1/schedules/{aid}", {"approval": "approved", "reviewed_by": art["sub"]}, mgr)[0], False)
expect("manager rejects post", call("PATCH", f"/api/records/v1/schedules/{aid}", {"approval": "rejected", "reviewed_by": mgr["sub"], "review_note": "Off brand"}, mgr)[0], True)
expect("artist re-captions and resubmits", call("PATCH", f"/api/records/v1/schedules/{aid}", {"approval": "pending", "caption": "Better"}, art)[0], True)
expect("manager approves post", call("PATCH", f"/api/records/v1/schedules/{aid}", {"approval": "approved", "reviewed_by": mgr["sub"]}, mgr)[0], True)
s, row = call("GET", f"/api/records/v1/schedules/{aid}", None, art)
expect("approval records reviewer and time", 200 if row["approval"] == "approved" and row["reviewed_at"] and row["review_note"] is None else 500, True)
expect("artist cannot re-caption approved post", call("PATCH", f"/api/records/v1/schedules/{aid}", {"caption": "Sneaky"}, art)[0], False)
expect("artist cannot reschedule approved post", call("PATCH", f"/api/records/v1/schedules/{aid}", {"scheduled_at": 1900000600}, art)[0], False)
expect("artist cannot cancel approved post", call("PATCH", f"/api/records/v1/schedules/{aid}", {"status": "cancelled"}, art)[0], False)
expect("artist cannot delete approved post", call("DELETE", f"/api/records/v1/schedules/{aid}", None, art)[0], False)
expect("manager deletes approved post", call("DELETE", f"/api/records/v1/schedules/{aid}", None, mgr)[0], True)
s, uid = create("schedules", {"agency_id": int(agency), "content_id": int(up), "social_account_id": int(social), "scheduled_at": 1900000000, "created_by": art["sub"]}, art)
call("PATCH", f"/api/records/v1/schedules/{uid}", {"approval": "approved", "reviewed_by": mgr["sub"]}, mgr)
expect("artist edits approved content", call("PATCH", f"/api/records/v1/contents/{up}", {"text_output": "Swapped text"}, art)[0], True)
expect("content edit sends post back for approval", 200 if call("GET", f"/api/records/v1/schedules/{uid}", None, art)[1]["approval"] == "pending" else 500, True)
expect("content with queued posts keeps its customer", call("PATCH", f"/api/records/v1/contents/{up}", {"customer_id": int(cust2)}, art)[0], False)
s, mid = create("schedules", {"agency_id": int(agency), "content_id": int(content), "social_account_id": int(social), "scheduled_at": 1900000000, "created_by": mgr["sub"]}, mgr)
expect("manager schedule is approved", 200 if call("GET", f"/api/records/v1/schedules/{mid}", None, mgr)[1]["approval"] == "approved" else 500, True)

s, fb = create("feedback", {"agency_id": int(agency), "user": art["sub"], "rating": 4, "comment": "Nice",
                           "author_name": "Fake", "created": 99999999999999}, art)
expect("artist leaves feedback", s, True)
expect("feedback rating must be 1-5", create("feedback", {"agency_id": int(agency), "user": art["sub"], "rating": 6}, art)[0], False)
expect("cannot leave feedback as someone else", create("feedback", {"agency_id": int(agency), "user": mgr["sub"], "rating": 5}, art)[0], False)
expect("manager leaves feedback", create("feedback", {"agency_id": int(agency), "user": mgr["sub"], "rating": 5}, mgr)[0], True)
expect("manager cannot read feedback", 200 if count("feedback", mgr) <= 0 else 500, True)
expect("artist cannot read own feedback", 200 if count("feedback", art) <= 0 else 500, True)
s, row = call("GET", f"/api/records/v1/feedback/{fb}", None, admin)
expect("admin reads feedback with server-set author and date", 200 if s == 200 and row["author_email"] == "artist@example.com"
       and row["author_name"] != "Fake" and row["created"] < 9999999999 else 500, True)

s, campm = create("campaigns", {"agency_id": int(agency), "customer_id": int(cust), "name": "Mover", "objective": "o", "created_by": mgr["sub"]}, mgr)
s, cm = create("contents", {"agency_id": int(agency), "campaign_id": int(campm), "customer_id": int(cust), "user": mgr["sub"], "kind": "image", "model": "m", "prompt": "p", "file": {"filename": "m.png", "content_type": "image/png", "data": PNG_1X1}}, mgr)
expect("unqueued campaign moves customer", call("PATCH", f"/api/records/v1/campaigns/{campm}", {"customer_id": int(cust2)}, mgr)[0], True)
expect("moving a campaign moves its content", 200 if call("GET", f"/api/records/v1/contents/{cm}", None, mgr)[1]["customer_id"] == int(cust2) else 500, True)
s, sm = create("schedules", {"agency_id": int(agency), "content_id": int(cm), "social_account_id": int(social2), "scheduled_at": 1900000000, "created_by": mgr["sub"]}, mgr)
expect("campaign with queued posts keeps its customer", call("PATCH", f"/api/records/v1/campaigns/{campm}", {"customer_id": int(cust)}, mgr)[0], False)
expect("content with queued posts keeps its campaign's customer", call("PATCH", f"/api/records/v1/contents/{cm}", {"campaign_id": int(camp)}, mgr)[0], False)
call("PATCH", f"/api/records/v1/schedules/{sm}", {"status": "cancelled"}, mgr)
call("PATCH", f"/api/records/v1/campaigns/{campm}", {"customer_id": int(cust)}, mgr)
call("PATCH", f"/api/records/v1/schedules/{sm}", {"status": "scheduled"}, mgr)
expect("campaign with a mismatched post can still be renamed", call("PATCH", f"/api/records/v1/campaigns/{campm}", {"customer_id": int(cust), "name": "Mover 2"}, mgr)[0], True)

if "--handlers" in sys.argv:
    import handler_checks
    handler_checks.run(call, create, count, expect, admin, mgr, art, int(agency), int(content), BASE,
                       usage=int(u0), customer=int(cust), art_start=start)

# --- Announcements: managers post, members get them live, admin cleans up ---
req = urllib.request.Request(BASE + "/api/_admin/user", method="POST", data=json.dumps(
    {"email": "other.manager@example.com", "password": PW, "verified": True, "admin": False}).encode())
req.add_header("content-type", "application/json")
req.add_header("authorization", f"Bearer {admin['auth_token']}")
req.add_header("csrf-token", admin.get("csrf_token", ""))
urllib.request.urlopen(req).read()
create("invites", {"agency_id": int(other), "email": "other.manager@example.com", "role": "manager", "invited_by": admin["sub"]}, admin)
omgr = login("other.manager@example.com")
create("members", {"agency_id": int(other), "user": omgr["sub"], "role": "manager", "email": "other.manager@example.com"}, omgr)

# --- An existing artist joins a second agency: invited directly, no temporary password ---
s, _ = create("invites", {"agency_id": int(other), "email": "artist@example.com", "role": "artist", "invited_by": omgr["sub"]}, omgr)
expect("second agency invites an existing artist", s, True)
s, b = call("POST", "/api/agency/team/artist-login", {"agency_id": int(other), "email": "artist@example.com", "password": "temppass123"}, omgr)
expect("existing artist gets no temporary password", s if isinstance(b, dict) and b.get("existing_account") is True else 500, True)
art = login("artist@example.com")
s, b = call("GET", f"/api/records/v1/invites?filter[agency_id]={int(other)}", None, art)
expect("existing artist sees the new invitation", s if s == 200 and len(b["records"]) == 1 else 500, True)
s, b = call("GET", "/api/records/v1/agency_names", None, art)
expect("invited artist sees the inviting agency's name", s if s == 200 and int(other) in {a["id"] for a in b["records"]} else 500, True)
s, b = call("GET", "/api/records/v1/agency_names", None, mgr)
expect("agency names stay hidden from other agencies", s if s == 200 and int(other) not in {a["id"] for a in b["records"]} else 500, True)
s, _ = create("members", {"agency_id": int(other), "user": art["sub"], "role": "artist", "email": "artist@example.com"}, art)
expect("existing artist accepts the second agency", s, True)
s, b = call("GET", f"/api/records/v1/members?filter[user]={art['sub']}", None, art)
expect("artist belongs to both agencies", s if s == 200 and len({m["agency_id"] for m in b["records"]}) == 2 else 500, True)

ta, art_events = listen("announcements", art)
to, other_events = listen("announcements", omgr)
tad, admin_events = listen("announcements", admin)
ann = {"agency_id": int(agency), "author": mgr["sub"], "author_email": "manager@example.com", "title": "Hello team", "body": "Shoot at 3"}
s, a1 = create("announcements", ann, mgr)
expect("manager posts announcement", s, True)
expect("artist cannot post announcement", create("announcements", {**ann, "author": art["sub"], "author_email": "artist@example.com"}, art)[0], False)
expect("admin does not post as agency", create("announcements", {**ann, "author": admin["sub"], "author_email": "admin@example.com"}, admin)[0], False)
expect("manager cannot post platform-wide", create("announcements", {**ann, "agency_id": None}, mgr)[0], False)
expect("cannot post as someone else", create("announcements", {**ann, "author_email": "x@example.com"}, mgr)[0], False)
expect("cannot backdate announcement", create("announcements", {**ann, "created": 1}, mgr)[0], False)
expect("other agency's manager cannot post here", create("announcements", {**ann, "author": omgr["sub"], "author_email": "other.manager@example.com"}, omgr)[0], False)
for t in (ta, to, tad):
    t.join()
got = lambda evs: [e for e in evs if isinstance(e, dict) and e.get("Insert", {}).get("id") == int(a1)]
expect("artist receives announcement live", 200 if art_events[:1] == [200] and got(art_events) else 500, True)
expect("admin receives announcement live", 200 if got(admin_events) else 500, True)
expect("other agency does not receive it", 200 if not got(other_events) else 500, True)
expect("other agency cannot list it", 200 if count("announcements", omgr) == 0 else 500, True)
expect("other agency cannot read campaign spend", call("GET", f"/api/records/v1/campaign_spend_view/{bc}", None, omgr)[0], False)
expect("artist lists announcement", 200 if count("announcements", art) >= 1 else 500, True)
s, rd = create("announcement_reads", {"user": art["sub"], "seen_until": 5}, art)
expect("user stores read marker", s, True)
expect("one read marker per user", create("announcement_reads", {"user": art["sub"], "seen_until": 6}, art)[0], False)
expect("cannot write another user's read marker", create("announcement_reads", {"user": mgr["sub"], "seen_until": 6}, art)[0], False)
expect("user updates read marker", call("PATCH", f"/api/records/v1/announcement_reads/{rd}", {"seen_until": 9}, art)[0], True)
expect("others cannot read a read marker", call("GET", f"/api/records/v1/announcement_reads/{rd}", None, mgr)[0], False)
expect("artist cannot delete announcement", call("DELETE", f"/api/records/v1/announcements/{a1}", None, art)[0], False)
s, a2 = create("announcements", {**ann, "title": "Second"}, mgr)
expect("author deletes own announcement", call("DELETE", f"/api/records/v1/announcements/{a2}", None, mgr)[0], True)
ta, art_events = listen("announcements", art)
to, other_events = listen("announcements", omgr)
s, ap = create("announcements", {"author": admin["sub"], "author_email": "admin@example.com", "title": "Maintenance tonight"}, admin)
expect("admin posts platform announcement", s, True)
for t in (ta, to):
    t.join()
got = lambda evs: [e for e in evs if isinstance(e, dict) and e.get("Insert", {}).get("id") == int(ap)]
expect("artist receives platform announcement live", 200 if got(art_events) else 500, True)
expect("other agency receives platform announcement live", 200 if got(other_events) else 500, True)
expect("other agency lists platform announcement", 200 if count("announcements", omgr) == 1 else 500, True)
expect("manager cannot delete platform announcement", call("DELETE", f"/api/records/v1/announcements/{ap}", None, mgr)[0], False)
expect("admin deletes platform announcement", call("DELETE", f"/api/records/v1/announcements/{ap}", None, admin)[0], True)
expect("admin cleans up announcements", call("DELETE", f"/api/records/v1/announcements/{a1}", None, admin)[0], True)

print(f"\n{len(failures)} failure(s)")
sys.exit(1 if failures else 0)
