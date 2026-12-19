#!/usr/bin/env python3
"""Local stand-in for the Facebook Graph and TikTok APIs, used to test the WASM handlers.

Point Admin > Platform settings at it:
  facebook_graph_base = http://127.0.0.1:4020/graph
  tiktok_api_base     = http://127.0.0.1:4020/tiktok
GET /log returns every request received.
"""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = 4020
LOG = []


class Handler(BaseHTTPRequestHandler):
    def _send(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _record(self):
        n = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(n) if n else b""
        u = urlparse(self.path)
        entry = {"method": self.command, "path": u.path, "query": parse_qs(u.query),
                 "content_type": self.headers.get("Content-Type", ""), "size": len(body),
                 "auth": self.headers.get("Authorization", "")}
        if "x-www-form-urlencoded" in entry["content_type"]:
            entry["form"] = {k: v[0] for k, v in parse_qs(body.decode()).items()}
        elif "json" in entry["content_type"]:
            entry["json"] = json.loads(body or b"{}")
        LOG.append(entry)
        return u.path, entry

    def do_GET(self):
        if self.path == "/log":
            return self._send(200, LOG)
        p, e = self._record()
        q = {k: v[0] for k, v in e["query"].items()}
        if p == "/graph/oauth/access_token":
            tok = "long-user-token" if q.get("grant_type") == "fb_exchange_token" else "short-user-token"
            return self._send(200, {"access_token": tok, "token_type": "bearer"})
        if p == "/graph/me/accounts":
            return self._send(200, {"data": [{"id": "page-1", "name": "Brand Page", "access_token": "page-token-1",
                                              "instagram_business_account": {"id": "ig-1", "username": "brand"}}]})
        if p.startswith("/graph/container-"):
            return self._send(200, {"status_code": "FINISHED"})
        if p == "/tiktok/v2/user/info/":
            return self._send(200, {"data": {"user": {"display_name": "Brand TikTok"}}})
        self._send(404, {"error": {"message": f"no mock for GET {p}"}})

    def do_POST(self):
        p, e = self._record()
        parts = p.split("/")
        f = e.get("form", {})
        if p.startswith("/stripe/"):
            if not e["auth"].startswith("Bearer sk_test_"):
                return self._send(401, {"error": {"message": "Invalid API Key provided"}})
            if p == "/stripe/v1/checkout/sessions":
                return self._send(200, {"id": "cs_test_new", "url": "https://checkout.stripe.test/cs_test_new"})
            if p == "/stripe/v1/billing_portal/sessions":
                return self._send(200, {"id": "bps_1", "url": "https://billing.stripe.test/p/session"})
            if p.startswith("/stripe/v1/subscriptions/"):
                cancel = f.get("cancel_at_period_end") == "true"
                return self._send(200, {"id": parts[-1], "status": "active", "cancel_at_period_end": cancel,
                                        "items": {"data": [{"current_period_end": 1893456000}]}})
        if p.startswith("/graph/") and p.endswith("/feed"):
            return self._send(200, {"id": f"{parts[2]}_feed1"})
        if p.startswith("/graph/") and p.endswith("/photos"):
            ok = "multipart/form-data" in e["content_type"] and e["size"] > 0
            return self._send(200 if ok else 400, {"id": "photo1", "post_id": f"{parts[2]}_photo1"})
        if p.startswith("/graph/") and p.endswith("/videos"):
            return self._send(200, {"id": "video1"})
        if p.startswith("/graph/") and p.endswith("/media"):
            return self._send(200, {"id": "container-1"})
        if p.startswith("/graph/") and p.endswith("/media_publish"):
            return self._send(200, {"id": "igmedia-1"})
        if p == "/tiktok/v2/oauth/token/":
            return self._send(200, {"access_token": "tt-access", "refresh_token": "tt-refresh",
                                    "expires_in": 86400, "open_id": "tt-open-1"})
        if p == "/tiktok/v2/post/publish/status/fetch/":
            return self._send(200, {"data": {"status": "PUBLISH_COMPLETE"}})
        if p == "/tiktok/v2/post/publish/video/init/":
            return self._send(200, {"data": {"publish_id": "tt-publish-1",
                                             "upload_url": f"http://127.0.0.1:{PORT}/tiktok/upload"}})
        self._send(404, {"error": {"message": f"no mock for POST {p}"}})

    def do_PUT(self):
        p, e = self._record()
        self._send(201 if p == "/tiktok/upload" else 404, {})

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    print(f"mock social APIs on http://127.0.0.1:{PORT}")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
