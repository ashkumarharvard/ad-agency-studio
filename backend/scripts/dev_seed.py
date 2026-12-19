#!/usr/bin/env python3
"""Creates verified local dev accounts against a running TrailBase.

Usage: TRAIL=/path/to/trail scripts/dev_seed.py [--password PW] [--base URL] [--depot DIR]
"""
import argparse
import json
import os
import pathlib
import subprocess
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
USERS = [("admin@example.com", True), ("manager@example.com", False), ("artist@example.com", False)]


def request(method, url, body=None, token=None, csrf=None):
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("content-type", "application/json")
    if token:
        req.add_header("authorization", f"Bearer {token}")
    if csrf:
        req.add_header("csrf-token", csrf)
    try:
        with urllib.request.urlopen(req) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as err:
        return err.code, err.read().decode()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--password", default="devpassword123")
    parser.add_argument("--base", default="http://127.0.0.1:4000")
    parser.add_argument("--depot", default=str(ROOT / "traildepot"))
    args = parser.parse_args()
    trail = os.environ.get("TRAIL", "trail")

    subprocess.run([trail, "--depot", args.depot, "user", "change-password",
                    "admin@localhost", args.password], check=True, capture_output=True)
    status, body = request("POST", f"{args.base}/api/auth/v1/login",
                           {"email": "admin@localhost", "password": args.password})
    assert status == 200, body
    tokens = json.loads(body)
    for email, admin in USERS:
        status, body = request("POST", f"{args.base}/api/_admin/user",
                               {"email": email, "password": args.password, "verified": True,
                                "admin": admin},
                               token=tokens["auth_token"], csrf=tokens.get("csrf_token"))
        print(email, status, body[:120])
    print(f"Password for all dev accounts (and admin@localhost): {args.password}")


if __name__ == "__main__":
    main()
