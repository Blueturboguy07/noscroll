#!/usr/bin/env python3
"""A fake publik for the CI sign-in check (ios-gate-layout-test.sh). Test builds only; never a release.

It answers like publik for one device, with the embedded sign-in (publik's /embed/claim/<code>):
  POST /api/v1/installs        a fake key for this device, its claim_url and its embed_url
  GET  /api/v1/wallet          "anonymous" until the embedded page linked the device, then "claimed"
  GET  /embed/claim/<code>     the sign-in page that the app shows in its own web view. Its script links the
                               device (POST /api/v1/installs/claim), then moves to /embed/done, like publik's page
  POST /api/v1/installs/claim  links the device
  GET  /embed/done             the last page: the app closes its web view here
  GET  /claim...               the site's claim page: the app must never open it (the log says so)
  POST anything else           200 (telemetry)
There is no "signed in anyway" fallback: the device is signed in only through the embedded page.
Each log line says whether the page was asked for by a browser (a "Safari/" user agent, for example an
SFSafariViewController sheet) or by the app's own web view (WKWebView sends no "Safari/" token).
Usage: fake-publik.py <port>
"""
import json
import sys
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
BASE = f"http://127.0.0.1:{PORT}"
CODE = "ABCD-2345"
STATE = {"claimed": False}
LOCK = threading.Lock()

EMBED_PAGE = """<!doctype html>
<meta name=viewport content='width=device-width'>
<title>Sign in with publik</title>
<h1>Sign in with publik (CI)</h1>
<p id=step>Linking this device...</p>
<script>
setTimeout(function () {
  fetch('/api/v1/installs/claim', { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"claim_code":"%s","confirm":true}' })
    .then(function () { window.location.replace('/embed/done?app=' + encodeURIComponent('publik NoScroll')); });
}, 1500);
</script>
""" % CODE

DONE_PAGE = """<!doctype html>
<meta name=viewport content='width=device-width'>
<h1>You are signed in.</h1><p>Go back to publik NoScroll. This closes by itself.</p>
"""


class Handler(BaseHTTPRequestHandler):
    def send(self, status, body, ctype="application/json"):
        data = body.encode() if isinstance(body, str) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("content-type", ctype)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def agent(self):
        ua = self.headers.get("user-agent") or ""
        return "a browser (Safari user agent)" if "Safari/" in ua else "the app's own web view"

    def do_POST(self):
        self.rfile.read(int(self.headers.get("content-length") or 0))
        if self.path.startswith("/api/v1/installs/claim"):
            with LOCK:
                STATE["claimed"] = True
            print(f"fake-publik: the embedded page linked this device ({self.agent()})", flush=True)
            return self.send(200, {"linked": True})
        if self.path.startswith("/api/v1/installs"):
            key = "pk_" + "cifake" + uuid.uuid4().hex  # a fake key, valid only on this fake publik
            return self.send(201, {"key": key, "install_id": str(uuid.uuid4()), "claim_state": "anonymous",
                                   "claim_url": f"{BASE}/claim/{CODE}", "embed_url": f"{BASE}/embed/claim/{CODE}",
                                   "base_url": BASE + "/api/v1"})
        return self.send(200, {"ok": True})

    def do_GET(self):
        if self.path.startswith("/embed/claim/"):
            print(f"fake-publik: embedded sign-in page opened by {self.agent()}", flush=True)
            return self.send(200, EMBED_PAGE, "text/html")
        if self.path.startswith("/embed/done"):
            print(f"fake-publik: the sign-in reached /embed/done in {self.agent()}", flush=True)
            return self.send(200, DONE_PAGE, "text/html")
        if self.path.startswith("/claim"):
            print(f"fake-publik: OLD claim page opened by {self.agent()} (the app must not open it)", flush=True)
            return self.send(200, "<!doctype html><h1>Old claim page</h1>", "text/html")
        if self.path.startswith("/api/v1/wallet"):
            with LOCK:
                claimed = STATE["claimed"]
            return self.send(200, {"claim_state": "claimed" if claimed else "anonymous",
                                   "claim_url": f"{BASE}/claim/{CODE}", "embed_url": f"{BASE}/embed/claim/{CODE}",
                                   "account": {"handle": "ci"} if claimed else None,
                                   "plan": {"kind": "none"}, "balance_micros": 0,
                                   "top_up_url": BASE + "/wallet"})
        if self.path.startswith("/health"):
            return self.send(200, {"ok": True})
        return self.send(404, {"error": {"type": "not_found", "message": "not found"}})

    def log_message(self, fmt, *args):
        print("fake-publik: " + (fmt % args), flush=True)


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
