#!/usr/bin/env python3
"""Local stand-in for the OpenRouter API, used for offline UI testing.

Run the app with --dart-define=OPENROUTER_BASE=http://127.0.0.1:4010/api/v1
"""
import base64
import json
from urllib.parse import parse_qs, urlparse
import struct
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 4010
with open(__file__.replace("mock_openrouter.py", "sample.mp4"), "rb") as f:
    SAMPLE_MP4 = f.read()
JOBS = {}


def png(r, g, b, size=256):
    raw = b"".join(b"\x00" + bytes([r, g, b]) * size for _ in range(size))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


LAST = {}
# Capability and pricing fields as OpenRouter's /models, /images/models and /videos/models return them.
CAPS = {
    "text": {"pricing": {"prompt": "0.00000015", "completion": "0.0000006"},
             "supported_parameters": ["max_tokens", "temperature", "top_p", "seed"],
             "architecture": {"input_modalities": ["text", "image"], "output_modalities": ["text"]}},
    "image": {"supported_parameters": {
        "aspect_ratio": {"type": "enum", "values": ["1:1", "4:5", "9:16", "16:9"]},
        "resolution": {"type": "enum", "values": ["1K", "2K", "4K"]},
        "quality": {"type": "enum", "values": ["low", "medium", "high"]},
        "input_references": {"type": "range", "min": 0, "max": 3}}},
    "video": {"supported_durations": [4, 6, 8], "supported_resolutions": ["720p", "1080p"],
              "supported_aspect_ratios": ["16:9", "9:16"], "generate_audio": True,
              "supported_frame_images": ["first_frame", "last_frame"],
              "pricing_skus": {"duration_seconds_with_audio": "0.12", "duration_seconds_without_audio": "0.10",
                               "duration_seconds_with_audio_720p": "0.10",
                               "duration_seconds_without_audio_720p": "0.08"}},
}
MODELS = {
    "text": [
        ("openai/gpt-4o-mini", "OpenAI: GPT-4o-mini"),
        ("anthropic/claude-3.5-haiku", "Anthropic: Claude 3.5 Haiku"),
        ("google/gemini-2.5-flash", "Google: Gemini 2.5 Flash"),
        ("meta-llama/llama-3.3-70b-instruct", "Meta: Llama 3.3 70B Instruct"),
        ("mistralai/mistral-small-3.2", "Mistral: Mistral Small 3.2"),
    ],
    "image": [
        ("google/gemini-2.5-flash-image", "Google: Nano Banana"),
        ("openai/gpt-5-image-mini", "OpenAI: GPT-5 Image Mini"),
        ("black-forest-labs/flux.2-pro", "Black Forest Labs: FLUX.2 Pro"),
    ],
    "video": [
        ("google/veo-3.1-fast", "Google: Veo 3.1 Fast"),
        ("openai/sora-2", "OpenAI: Sora 2"),
    ],
}


class Handler(BaseHTTPRequestHandler):
    def _send(self, status, body, ctype="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.end_headers()
        self.wfile.write(data)

    def do_OPTIONS(self):
        self._send(204, b"")

    def _authorized(self):
        if not self.headers.get("Authorization", "").startswith("Bearer sk-or-"):
            self._send(401, {"error": {"code": 401, "message": "Invalid API key"}})
            return False
        return True

    def do_GET(self):
        p = self.path.split("?")[0]
        if p in ("/api/v1/models", "/api/v1/images/models", "/api/v1/videos/models"):
            kind = "image" if "image" in self.path else "video" if "video" in self.path else "text"
            data = [{"id": i, "name": n, **CAPS[kind]} for i, n in MODELS[kind]]
            return self._send(200, {"data": data})
        if not self._authorized():
            return
        if p == "/api/v1/key":
            return self._send(200, {"data": {"label": "mock", "usage": 1.25, "usage_monthly": 0.75,
                                             "limit": 10, "limit_remaining": 8.75}})
        if p == "/api/v1/generation":
            gid = parse_qs(urlparse(self.path).query).get("id", [""])[0]
            if not gid.startswith("gen-"):
                return self._send(404, {"error": {"message": "generation not found"}})
            # The billed total differs slightly from the reported cost, as it can on OpenRouter.
            return self._send(200, {"data": {"id": gid, "total_cost": 0.000125, "usage": 0.000125,
                                             "native_tokens_prompt": 44, "native_tokens_completion": 130,
                                             "is_byok": False, "cancelled": False}})
        if p == "/api/v1/_last":
            # Test helper: the last request body per endpoint (completions, images, videos).
            return self._send(200, LAST)
        if p == "/api/v1/credits":
            return self._send(200, {"data": {"total_credits": 25.0, "total_usage": 3.4}})
        if p.startswith("/api/v1/videos/") and p.endswith("/content"):
            return self._send(200, SAMPLE_MP4, "video/mp4")
        if p.startswith("/api/v1/videos/"):
            jid = p.rsplit("/", 1)[1]
            JOBS[jid] = JOBS.get(jid, 0) + 1
            if JOBS[jid] < 2:
                return self._send(200, {"id": jid, "polling_url": self._url(p), "status": "in_progress", "progress": 50})
            return self._send(200, {"id": jid, "polling_url": self._url(p), "status": "completed",
                                    "generation_id": "gen-" + jid,
                                    "unsigned_urls": [self._url(p + "/content")],
                                    "usage": {"cost": 0.5}})
        self._send(404, {"error": {"message": "not found"}})

    def _url(self, path):
        return f"http://{self.headers.get('Host', f'127.0.0.1:{PORT}')}{path}"

    def do_POST(self):
        if not self._authorized():
            return
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        p = self.path.split("?")[0]
        LAST[p.rsplit("/", 1)[-1]] = body
        if p == "/api/v1/chat/completions":
            prompt = body["messages"][-1]["content"]
            if isinstance(prompt, list):
                images = sum(1 for part in prompt if part.get("type") == "image_url")
                prompt = " ".join(part.get("text", "") for part in prompt if part.get("type") == "text")
                prompt += f" [{images} image(s) attached]"
            system = next((m["content"] for m in body["messages"] if m["role"] == "system"), "")
            text = f"[mock {body['model']}] Ad copy for: {prompt}\n\n{('Context used: ' + system) if system else ''}"
            return self._send(200, {"id": "gen-text-1", "choices": [{"message": {"role": "assistant", "content": text}}],
                                    "usage": {"prompt_tokens": 42, "completion_tokens": 128, "total_tokens": 170, "cost": 0.000123}})
        if p == "/api/v1/images":
            return self._send(200, {"data": [{"b64_json": base64.b64encode(png(80, 120, 220)).decode(),
                                              "media_type": "image/png"}],
                                    "usage": {"input_tokens": 20, "output_tokens": 1290, "total_tokens": 1310, "cost": 0.039}})
        if p == "/api/v1/videos":
            jid = f"gen-vid-{len(JOBS) + 1}"
            JOBS[jid] = 0
            return self._send(202, {"id": jid, "polling_url": self._url(f"/api/v1/videos/{jid}"), "status": "pending"})
        self._send(404, {"error": {"message": "not found"}})


if __name__ == "__main__":
    print(f"Mock OpenRouter on http://127.0.0.1:{PORT}/api/v1")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
