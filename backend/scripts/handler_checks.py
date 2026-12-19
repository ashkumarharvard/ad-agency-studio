"""End-to-end checks for the Rust WASM handlers; run via `smoke_test.py --handlers`.

Needs mock_social.py on :4020 and TrailBase started with --runtime-root-fs <depot>/uploads.
"""
import base64
import hashlib
import hmac
import json
import pathlib
import time
import urllib.error
import urllib.parse
import urllib.request

MOCK = "http://127.0.0.1:4020"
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


def run(call, create, count, expect, admin, mgr, art, agency, image_content, base):
    s, body = raw("GET", f"{base}/api/agency/health")
    expect("handler health endpoint", s, True)

    expect("admin configures platform", call("PATCH", "/api/records/v1/platform_settings/1", {
        "public_url": base, "stripe_webhook_secret": SECRET,
        "facebook_graph_base": f"{MOCK}/graph", "tiktok_api_base": f"{MOCK}/tiktok"}, admin)[0], True)

    s, ps = call("GET", "/api/records/v1/platform_settings_view/1", None, admin)
    expect("platform view masks secrets", 200 if s == 200 and ps["stripe_webhook_secret_hint"] == "••••" + SECRET[-4:] and "stripe_webhook_secret" not in ps and "media_secret" not in ps else 500, True)

    # Stripe: checkout completes the pending payment created by "Pay by card".
    event = {"id": "evt_1", "type": "checkout.session.completed", "data": {"object": {
        "id": "cs_test_1", "client_reference_id": f"agency-{agency}-2026-12", "payment_status": "paid",
        "amount_total": 9900, "customer": "cus_123"}}}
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
    expect("instagram media URL serves the image", 200 if s == 200 and img.startswith(b"\x89PNG") else 500, True)
    expect("tampered media URL rejected", raw("GET", media_url[:-2] + "00")[0] if media_url else 200, False)
    up = [e for e in log if e["path"] == "/tiktok/upload"]
    expect("tiktok received full video", 200 if up and up[-1]["size"] == len(mp4) else 500, True)
