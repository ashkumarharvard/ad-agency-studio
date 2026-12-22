"""End-to-end checks for the Rust WASM handlers; run via `smoke_test.py --handlers`.

Needs mock_social.py on :4020 and TrailBase started with --runtime-root-fs <depot>/uploads.
"""
import base64
import hashlib
import hmac
import json
import os
import pathlib
import sqlite3
import time
import urllib.error
import urllib.parse
import urllib.request

MOCK = "http://127.0.0.1:4020"
MOCK_OR = "http://127.0.0.1:4010/api/v1"
SECRET = "whsec_test_secret"


def raw(method, url, body=b"", headers=None):
    req = urllib.request.Request(url, method=method, data=body or None, headers=headers or {})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def stripe_event(base, event, secret=SECRET):
    body = json.dumps(event).encode()
    ts = int(time.time())
    sig = hmac.new(secret.encode(), f"{ts}.".encode() + body, hashlib.sha256).hexdigest()
    return raw("POST", f"{base}/api/agency/stripe/webhook", body,
               {"stripe-signature": f"t={ts},v1={sig}", "content-type": "application/json"})


def wait_for(fn, secs=80):
    deadline = time.time() + secs
    while time.time() < deadline:
        v = fn()
        if v:
            return v
        time.sleep(3)
    return None


def run(call, create, count, expect, admin, mgr, art, agency, image_content, base, usage=None, customer=None, art_start=None):
    s, body = raw("GET", f"{base}/api/agency/health")
    expect("handler health endpoint", s, True)

    expect("admin configures platform", call("PATCH", "/api/records/v1/platform_settings/1", {
        "public_url": base, "stripe_webhook_secret": SECRET,
        "facebook_graph_base": f"{MOCK}/graph", "tiktok_api_base": f"{MOCK}/tiktok",
        "stripe_api_base": f"{MOCK}/stripe", "openrouter_api_base": MOCK_OR}, admin)[0], True)

    s, ps = call("GET", "/api/records/v1/platform_settings_view/1", None, admin)
    expect("platform view masks secrets", 200 if s == 200 and ps["stripe_webhook_secret_hint"] == "••••" + SECRET[-4:] and "stripe_webhook_secret" not in ps and "media_secret" not in ps else 500, True)

    # Stripe: a completed subscription Checkout (created by the checkout handler) activates the agency.
    event = {"id": "evt_1", "type": "checkout.session.completed", "data": {"object": {
        "id": "cs_test_1", "client_reference_id": f"agency-{agency}", "payment_status": "paid",
        "mode": "subscription", "metadata": {"agency_id": str(agency)}, "amount_total": 9900, "customer": "cus_123"}}}
    expect("stripe webhook rejects bad signature", stripe_event(base, event, "whsec_wrong")[0], False)
    expect("stripe webhook accepted", stripe_event(base, event)[0], True)
    expect("stripe webhook replay accepted", stripe_event(base, event)[0], True)
    s, pays = call("GET", f"/api/records/v1/payments?filter[agency_id]={agency}", None, mgr)
    paid = [p for p in pays["records"] if p["status"] == "paid"]
    expect("payment marked paid exactly once", 200 if len(paid) == 1 and paid[0]["reference"] == "cs_test_1" else 500, True)
    s, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
    paid_until = a["paid_until"] or 0
    expect("subscription activated", 200 if a["subscription_status"] == "active" and paid_until > time.time() + 29 * 86400 else 500, True)
    renewal = {"id": "evt_2", "type": "invoice.paid", "data": {"object": {
        "id": "in_1", "customer": "cus_123", "subscription": "sub_1", "billing_reason": "subscription_cycle",
        "amount_paid": 9900}}}
    one_off = {"id": "evt_3", "type": "invoice.payment_failed", "data": {"object": {
        "id": "in_2", "customer": "cus_123", "billing_reason": "manual", "amount_due": 500}}}
    expect("non-subscription invoice ignored", stripe_event(base, one_off)[0], True)
    expect("stripe renewal accepted", stripe_event(base, renewal)[0], True)
    s, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
    expect("renewal extends subscription", 200 if a["paid_until"] >= paid_until + 29 * 86400 else 500, True)

    # Stripe subscriptions: Checkout, Customer Portal and cancel anytime, all via the handlers.
    def stripe_api(action, tok, **extra):
        return call("POST", f"/api/agency/stripe/{action}", {"agency_id": agency, "return_url": base, **extra}, tok)
    expect("checkout needs the stripe key", stripe_api("checkout", mgr)[0], False)
    expect("admin sets stripe key and price", call("PATCH", "/api/records/v1/platform_settings/1", {
        "stripe_secret_key": "sk_test_platform", "stripe_price_id": "price_monthly"}, admin)[0], True)
    s, ps = call("GET", "/api/records/v1/platform_settings_view/1", None, admin)
    expect("stripe key is write-only", 200 if ps.get("stripe_secret_key_hint") == "••••form" and "stripe_secret_key" not in ps else 500, True)
    expect("manager cannot set agency price", call("PATCH", f"/api/records/v1/agencies/{agency}", {"stripe_price_id": "price_free"}, mgr)[0], False)
    expect("artist cannot start checkout", stripe_api("checkout", art)[0], False)
    expect("checkout rejects a non-http return url", stripe_api("checkout", mgr, return_url="javascript:alert(1)")[0], False)
    s, r = stripe_api("checkout", mgr)
    expect("manager gets checkout url", 200 if s == 200 and r["url"].startswith("https://checkout.stripe.test/") else 500, True)
    log = json.loads(raw("GET", f"{MOCK}/log")[1])
    f = [e for e in log if e["path"] == "/stripe/v1/checkout/sessions"][-1]["form"]
    expect("checkout is a subscription for this agency", 200 if f["mode"] == "subscription" and f["line_items[0][price]"] == "price_monthly"
           and f["metadata[agency_id]"] == str(agency) and f["customer"] == "cus_123" else 500, True)
    sub = {"id": "evt_sub", "type": "customer.subscription.updated", "data": {"object": {
        "id": "sub_1", "customer": "cus_123", "status": "active", "cancel_at_period_end": False,
        "items": {"data": [{"current_period_end": 1893456000}]}}}}
    expect("subscription webhook accepted", stripe_event(base, sub)[0], True)
    s, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
    expect("subscription linked to agency", 200 if a["stripe_subscription_id"] == "sub_1" and a["paid_until"] >= 1893456000 else 500, True)
    expect("second checkout refused", stripe_api("checkout", mgr)[0], False)
    s, r = stripe_api("portal", mgr)
    expect("manager opens billing portal", 200 if s == 200 and "billing.stripe.test" in r["url"] else 500, True)
    s, r = stripe_api("cancel", mgr)
    log = json.loads(raw("GET", f"{MOCK}/log")[1])
    c = [e for e in log if e["path"] == "/stripe/v1/subscriptions/sub_1"][-1]
    s2, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
    expect("manager cancels at period end", 200 if s == 200 and c["form"]["cancel_at_period_end"] == "true"
           and a["cancel_at_period_end"] == 1 and a["subscription_status"] == "active" else 500, True)
    s, r = stripe_api("cancel", mgr, resume=True)
    s2, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
    expect("manager resumes subscription", 200 if s == 200 and a["cancel_at_period_end"] == 0 else 500, True)
    expect("artist cannot cancel", stripe_api("cancel", art)[0], False)

    # OAuth "Connect account" for an agency customer.
    cust = call("GET", f"/api/records/v1/customers_view?filter[agency_id]={agency}&filter[name]=Acme", None, mgr)[1]["records"][0]["id"]
    expect("manager sets customer apps", call("PATCH", f"/api/records/v1/customers/{cust}", {
        "facebook_app_id": "fb-app", "facebook_app_secret": "fb-secret",
        "tiktok_client_key": "tt-key", "tiktok_client_secret": "tt-secret"}, mgr)[0], True)
    s, cust_noapp = create("customers", {"agency_id": int(agency), "name": "No Apps", "created_by": mgr["sub"]}, mgr)
    expect("oauth needs the customer's own app", call("POST", "/api/agency/oauth/facebook/start", {"agency_id": agency, "customer_id": int(cust_noapp)}, mgr)[0], False)
    expect("oauth needs a customer", call("POST", "/api/agency/oauth/facebook/start", {"agency_id": agency}, mgr)[0], False)
    expect("artist cannot start oauth", call("POST", "/api/agency/oauth/facebook/start", {"agency_id": agency, "customer_id": cust}, art)[0], False)
    s, b = call("POST", "/api/agency/oauth/facebook/start", {"agency_id": agency, "customer_id": cust}, mgr)
    expect("manager starts facebook oauth", s, True)
    q = urllib.parse.parse_qs(urllib.parse.urlparse(b["url"]).query) if s == 200 else {}
    expect("facebook dialog URL has state and redirect", 200 if q.get("state") and q["redirect_uri"][0] == f"{base}/api/agency/oauth/facebook/callback" else 500, True)
    before = count("social_accounts_view", mgr)
    cb = f"{base}/api/agency/oauth/facebook/callback?code=abc&state={q.get('state', [''])[0]}"
    s, html = raw("GET", cb)
    expect("facebook callback connects page and instagram", 200 if b"Connected 1 Facebook page(s) and 1 Instagram" in html else 500, True)
    expect("two social accounts added", 200 if count("social_accounts_view", mgr) == before + 2 else 500, True)
    s, html = raw("GET", cb)
    expect("oauth state cannot be reused", 200 if b"expired" in html else 500, True)
    s, b = call("POST", "/api/agency/oauth/tiktok/start", {"agency_id": agency, "customer_id": cust}, mgr)
    q = urllib.parse.parse_qs(urllib.parse.urlparse(b["url"]).query)
    state = q["state"][0]
    expect("tiktok authorize url uses PKCE", 200 if q.get("code_challenge_method") == ["S256"] and len(q.get("code_challenge", [""])[0]) == 64 else 500, True)
    s, html = raw("GET", f"{base}/api/agency/oauth/tiktok/callback?code=xyz&state={state}")
    expect("tiktok callback connects account", 200 if b"Brand TikTok" in html else 500, True)

    # Scheduled publishing by the minutely job.
    accts = {a["platform"]: a["id"] for a in call("GET", f"/api/records/v1/social_accounts_view?filter[agency_id]={agency}&filter[external_id][$ne]=", None, mgr)[1]["records"] if a.get("external_id")}
    mp4 = (pathlib.Path(__file__).parent / "sample.mp4").read_bytes()
    _, text_c = create("contents", {"agency_id": agency, "customer_id": cust, "user": mgr["sub"], "kind": "text", "model": "m", "prompt": "p", "text_output": "Big sale today"}, mgr)
    _, video_c = create("contents", {"agency_id": agency, "customer_id": cust, "user": mgr["sub"], "kind": "video", "source": "uploaded", "model": "upload", "prompt": "clip", "file": {"filename": "clip.mp4", "content_type": "video/mp4", "data": base64.b64encode(mp4).decode()}}, mgr)
    due = int(time.time()) - 5
    jobs = [(text_c, "facebook"), (image_content, "facebook"), (image_content, "instagram"), (video_c, "tiktok"), (text_c, "tiktok")]
    ids = []
    for content_id, platform in jobs:
        s, sid = create("schedules", {"agency_id": agency, "content_id": int(content_id), "social_account_id": accts[platform], "caption": f"via {platform}", "scheduled_at": due, "created_by": mgr["sub"]}, mgr)
        ids.append(sid)
    deadline = time.time() + 90
    states = {}
    while time.time() < deadline:
        states = {i: call("GET", f"/api/records/v1/schedules/{i}", None, mgr)[1] for i in ids}
        if all(r["status"] not in ("scheduled", "publishing") for r in states.values()):
            break
        time.sleep(3)
    st = [states[i]["status"] for i in ids]
    print("    schedule results:", [(s, states[i].get("external_post_id") or states[i].get("error")) for s, i in zip(st, ids)])
    expect("job posts text to facebook", 200 if st[0] == "posted" else 500, True)
    expect("job posts image to facebook", 200 if st[1] == "posted" else 500, True)
    expect("job posts image to instagram", 200 if st[2] == "posted" and states[ids[2]]["external_post_id"] == "igmedia-1" else 500, True)
    expect("job posts video to tiktok", 200 if st[3] == "posted" else 500, True)
    expect("job rejects text on tiktok", 200 if st[4] == "failed" and "video" in (states[ids[4]]["error"] or "") else 500, True)

    log = json.loads(raw("GET", f"{MOCK}/log")[1])
    ig = [e for e in log if e["path"].endswith("/media") and e["method"] == "POST"]
    media_url = ig[-1]["form"]["image_url"] if ig else ""
    s, img = raw("GET", media_url) if media_url else (0, b"")
    expect("instagram gets PNG converted to JPEG", 200 if s == 200 and media_url.endswith("/jpeg") and img.startswith(b"\xff\xd8\xff") else 500, True)
    s, img = raw("GET", media_url[:-len("/jpeg")]) if media_url else (0, b"")
    expect("original PNG is unchanged", 200 if s == 200 and img.startswith(b"\x89PNG") else 500, True)
    expect("tampered media URL rejected", raw("GET", media_url[:-len("/jpeg")][:-2] + "00/jpeg")[0] if media_url else 200, False)
    up = [e for e in log if e["path"] == "/tiktok/upload"]
    expect("tiktok received full video", 200 if up and up[-1]["size"] == len(mp4) else 500, True)

    # Reconciliation job: OpenRouter's billed cost replaces the reported one; key spend per customer.
    if usage:
        def verified():
            r = call("GET", f"/api/records/v1/usage_records/{usage}", None, mgr)[1]
            return r if r.get("verified_at") else None
        r = wait_for(verified)
        expect("job records OpenRouter's billed cost", 200 if r and abs(r["billed_cost"] - 0.000125) < 1e-9
               and r["cost"] == 0.01 and r["total_tokens"] == 174 else 500, True)
        c = wait_for(lambda: (lambda x: x if x.get("openrouter_checked_at") else None)(
            call("GET", f"/api/records/v1/customers_view/{customer}", None, mgr)[1]))
        expect("job stores the customer's OpenRouter spend", 200 if c and c["openrouter_usage_month"] == 0.75
               and c["openrouter_limit_remaining"] == 8.75 and not c["openrouter_check_error"] else 500, True)

    # Abandoned generations: needs direct access to the test database to age the rows.
    db = os.environ.get("TEST_DB")
    if usage and db:
        _, vid = create("usage_records", {**art_start, "kind": "video"}, art)
        call("PATCH", f"/api/records/v1/usage_records/{vid}", {"job_id": "gen-vid-99"}, art)
        _, txt = create("usage_records", {**art_start, "kind": "text"}, art)
        raw("GET", f"{MOCK_OR}/videos/gen-vid-99", headers={"Authorization": "Bearer sk-or-test"})
        with sqlite3.connect(db) as con:
            con.create_function("unixepoch", 0, lambda: int(time.time()))  # triggers; Python's SQLite may predate it
            con.execute("UPDATE usage_records SET created = created - 3600, updated = CAST(strftime('%s','now') AS INTEGER) - 3600 WHERE id IN (?, ?)", (vid, txt))
        def settled():
            v = call("GET", f"/api/records/v1/usage_records/{vid}", None, art)[1]
            t = call("GET", f"/api/records/v1/usage_records/{txt}", None, art)[1]
            return (v, t) if v["status"] != "started" and t["status"] != "started" else None
        v, t = wait_for(settled) or ({}, {})
        expect("job finishes an abandoned video job", 200 if v.get("status") == "succeeded" and v.get("cost") == 0.5
               and v.get("generation_id") == "gen-gen-vid-99" else 500, True)
        expect("job flags an abandoned text call", 200 if t.get("status") == "interrupted" else 500, True)

    deleted = {"id": "evt_del", "type": "customer.subscription.deleted", "data": {"object": {"id": "sub_1", "customer": "cus_123"}}}
    expect("subscription deletion accepted", stripe_event(base, deleted)[0], True)
    s, a = call("GET", f"/api/records/v1/agencies/{agency}", None, mgr)
    expect("deleted subscription cancels agency", 200 if a["subscription_status"] == "cancelled" else 500, True)

    # --- Manager-created artist logins (no verification email needed) ---
    em, path = "temp.artist@example.com", "/api/agency/team/artist-login"
    login_req = lambda tok, email=em, pw="temppass123": call("POST", path, {"agency_id": agency, "email": email, "password": pw}, tok)[0]
    expect("artist login needs a pending invitation", login_req(mgr), False)
    create("invites", {"agency_id": agency, "email": em, "role": "artist", "invited_by": mgr["sub"]}, mgr)
    expect("artist cannot create logins", login_req(art), False)
    expect("short temporary password rejected", login_req(mgr, pw="short"), False)
    expect("manager creates artist login", login_req(mgr), True)
    s, b = call("POST", path, {"agency_id": agency, "email": em, "password": "other12345"}, mgr)
    expect("second login leaves the account alone", s if b.get("existing_account") is True else 500, True)
    s, tok = call("POST", "/api/auth/v1/login", {"email": em, "password": "temppass123"})
    expect("artist signs in with the temporary password", s, True)
    if s == 200:
        sub = json.loads(base64.urlsafe_b64decode(tok["auth_token"].split(".")[1] + "=="))["sub"]
        member = {"agency_id": agency, "user": sub, "role": "artist", "email": em}
        s, st = call("GET", "/api/agency/me/password-status", None, tok)
        expect("temporary password must be changed", s if st.get("must_change") is True else 500, True)
        expect("cannot join before choosing a new password", create("members", member, tok)[0], False)
        change = lambda old: call("POST", "/api/auth/v1/change_password", {"old_password": old, "new_password": "artistown123", "new_password_repeat": "artistown123"}, tok)[0]
        expect("wrong temporary password cannot change it", change("wrongpass123"), False)
        expect("artist sets own password", change("temppass123"), True)
        expect("temporary password no longer works", call("POST", "/api/auth/v1/login", {"email": em, "password": "temppass123"})[0], False)
        s, tok = call("POST", "/api/auth/v1/login", {"email": em, "password": "artistown123"})
        expect("artist signs in with own password", s, True)
        s, st = call("GET", "/api/agency/me/password-status", None, tok)
        expect("no password change needed afterwards", s if st.get("must_change") is False else 500, True)
        expect("artist accepts the invitation", create("members", member, tok)[0], True)
    dual = "dual.invite@example.com"
    create("invites", {"agency_id": agency, "email": dual, "role": "artist", "invited_by": mgr["sub"]}, mgr)
    other_agency = create("agencies", {"name": "Other Co"}, admin)[1]
    create("invites", {"agency_id": int(other_agency), "email": dual, "role": "manager", "invited_by": admin["sub"]}, admin)
    expect("no login for an email with another pending invitation", login_req(mgr, email=dual), False)
    create("invites", {"agency_id": agency, "email": "admin@example.com", "role": "artist", "invited_by": mgr["sub"]}, mgr)
    s, b = call("POST", path, {"agency_id": agency, "email": "admin@example.com", "password": "temppass123"}, mgr)
    expect("existing account is invited without a new password", s if b.get("existing_account") is True else 500, True)
    s, _ = call("POST", "/api/auth/v1/login", {"email": "admin@example.com", "password": "devpassword123"})
    expect("existing account keeps its password", s, True)
