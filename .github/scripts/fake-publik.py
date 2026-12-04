#!/usr/bin/env python3
"""A fake publik for the CI sign-in check (ios-gate-layout-test.sh). Test builds only; never a release.

It answers like publik for one device, with the embedded sign-in (publik's /embed/claim/<code>) and, since 0.1.8,
the Google and GitHub buttons in the system sign-in sheet (`?signin=sheet&cb=<scheme>://publik-signin-done`):
  POST /api/v1/installs        a fake key for this device, its claim_url and its embed_url
  GET  /api/v1/wallet          "anonymous" until the embedded page linked the device, then "claimed"
  GET  /embed/claim/<code>     the sign-in page that the app shows in its own web view. With signin=sheet and a good
                               cb it acts like a press on "Continue with Google": it asks the app for the sheet with
                               moves to publik-signin://oauth?url=… (first two addresses the app must refuse, then
                               publik's /signin-popup page), then it waits for the session like publik's page
                               (GET /api/embed/oauth?nonce=…). With the session it links the device and moves to
                               /embed/done. With no session after 25 s (the sheet was cancelled) it says it is still
                               open (POST /ci/still-open) and links the device, as a person who then uses the email
                               and password. Without signin=sheet it links the device at once (the old page).
  GET  /signin-popup           publik's sign-in window, for the sheet: it hands the session over
                               (POST /api/embed/oauth {nonce}), then moves to the cb address, which ends the sheet
  POST /api/embed/oauth        keeps the session for the nonce; GET gives it once, 3 s later (so the sheet ends first)
  POST /api/v1/installs/claim  links the device
  GET  /embed/done             the last page: the app closes its web view here
  GET  /claim...               the site's claim page: the app must never open it (the log says so)
  GET  /not-the-popup          a page the app must never open in the sheet (the log says so)
  POST anything else           200 (telemetry)
There is no "signed in anyway" fallback: the device is signed in only through the embedded page.
Each log line says whether the page was asked for by a browser (a "Safari/" user agent: the system sign-in sheet, or
an SFSafariViewController sheet) or by the app's own web view (WKWebView sends no "Safari/" token).
Usage: fake-publik.py <port>
"""
import json
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8787
BASE = f"http://127.0.0.1:{PORT}"
CODE = "ABCD-2345"
STATE = {"claimed": False}
SESSIONS = {}  # nonce -> (time of the hand-over, taken)
LOCK = threading.Lock()

EMBED_PAGE = """<!doctype html>
<meta name=viewport content='width=device-width'>
<title>Sign in with publik</title>
<h1>Sign in with publik (CI)</h1>
<p id=step>One moment...</p>
<script>
var CODE = '%s';
var q = new URLSearchParams(location.search);
var cb = q.get('cb') || '';
// publik's rule for cb (lib/embed/paths.ts SHEET_CALLBACK_RE).
var sheet = q.get('signin') === 'sheet' && /^(?!https?:|javascript:|data:|file:)[a-z][a-z0-9+.-]{1,40}:\\/\\/publik-signin-done$/.test(cb);
function say(path, body) { return fetch(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body || {}) }); }
function link() {
  say('/api/v1/installs/claim', { claim_code: CODE, confirm: true })
    .then(function () { window.location.replace('/embed/done?app=' + encodeURIComponent('publik NoScroll')); });
}
say('/ci/mode', { sheet: sheet, cb: cb });
if (!sheet) {
  setTimeout(link, 1500);
} else {
  document.getElementById('step').textContent = 'Continue with Google';
  var bytes = new Uint8Array(32); crypto.getRandomValues(bytes);
  var nonce = Array.from(bytes, function (b) { return b.toString(16).padStart(2, '0'); }).join('');
  var popup = location.origin + '/signin-popup?provider=google&code=' + encodeURIComponent(CODE) + '&n=' + nonce + '&cb=' + encodeURIComponent(cb);
  var ask = function (url) { window.location.href = 'publik-signin://oauth?url=' + encodeURIComponent(url); };
  // Two requests the app must refuse: a publik page that is not /signin-popup, and another site.
  setTimeout(function () { ask(location.origin + '/not-the-popup?provider=google&n=' + nonce); }, 800);
  setTimeout(function () { ask('https://example.com/signin-popup?provider=google&n=' + nonce); }, 1600);
  // Then the press on "Continue with Google", as publik's page makes it.
  setTimeout(function () { ask(popup); say('/ci/asked', {}); }, 2400);
  var started = Date.now() + 2400;
  var poll = function () {
    fetch('/api/embed/oauth?nonce=' + nonce, { cache: 'no-store' }).then(function (r) { return r.json(); }).then(function (b) {
      if (b && b.access_token) { say('/ci/took-session', {}); return link(); }
      if (Date.now() - started > 25000) { say('/ci/still-open', {}); return link(); }
      setTimeout(poll, 1000);
    }, function () { setTimeout(poll, 1000); });
  };
  setTimeout(poll, 3400);
}
</script>
""" % CODE

POPUP_PAGE = """<!doctype html>
<meta name=viewport content='width=device-width'>
<title>Sign in to publik NoScroll?</title>
<h1>Sign in to publik NoScroll?</h1>
<p>You are ci@example.com on publik (CI).</p>
<button id=go>Continue</button>
<script>
var q = new URLSearchParams(location.search);
function go() {
  fetch('/api/embed/oauth', { method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer ci-session' },
                              body: JSON.stringify({ nonce: q.get('n') || '' }) })
    .then(function () { var cb = q.get('cb'); if (cb) window.location.assign(cb); else window.close(); });
}
document.getElementById('go').onclick = go;
setTimeout(go, 1000); // CI: the person presses Continue
</script>
"""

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
        self.send_header("cache-control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def agent(self):
        ua = self.headers.get("user-agent") or ""
        return "a browser (Safari user agent)" if "Safari/" in ua else "the app's own web view"

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("content-length") or 0))
        try:
            body = json.loads(raw or b"{}")
        except ValueError:
            body = {}
        path = urlsplit(self.path).path
        if path == "/api/v1/installs/claim":
            with LOCK:
                STATE["claimed"] = True
            print(f"fake-publik: the embedded page linked this device ({self.agent()})", flush=True)
            return self.send(200, {"linked": True})
        if path.startswith("/api/v1/installs"):
            key = "pk_" + "cifake" + uuid.uuid4().hex  # a fake key, valid only on this fake publik
            return self.send(201, {"key": key, "install_id": str(uuid.uuid4()), "claim_state": "anonymous",
                                   "claim_url": f"{BASE}/claim/{CODE}", "embed_url": f"{BASE}/embed/claim/{CODE}",
                                   "base_url": BASE + "/api/v1"})
        if path == "/api/embed/oauth":
            nonce = str(body.get("nonce") or "")
            if len(nonce) != 64 or (self.headers.get("authorization") or "") != "Bearer ci-session":
                print(f"fake-publik: a bad session hand-over ({self.agent()})", flush=True)
                return self.send(400, {"error": "invalid_nonce"})
            with LOCK:
                SESSIONS[nonce] = (time.time(), False)
            print(f"fake-publik: the sign-in sheet handed the session over ({self.agent()})", flush=True)
            return self.send(200, {"ok": True})
        if path == "/ci/mode":
            print(f"fake-publik: the embedded page runs in {self.agent()}: sheet={'yes' if body.get('sheet') else 'no'}"
                  f" cb={body.get('cb') or '-'}", flush=True)
            return self.send(200, {"ok": True})
        if path == "/ci/asked":
            print(f"fake-publik: the embedded page asked for the sign-in sheet ({self.agent()})", flush=True)
            return self.send(200, {"ok": True})
        if path == "/ci/took-session":
            print(f"fake-publik: the embedded page took the session from the sheet ({self.agent()})", flush=True)
            return self.send(200, {"ok": True})
        if path == "/ci/still-open":
            print(f"fake-publik: no session after the sheet; the embedded page is still open in {self.agent()}", flush=True)
            return self.send(200, {"ok": True})
        return self.send(200, {"ok": True})

    def do_GET(self):
        parts = urlsplit(self.path)
        path, query = parts.path, parse_qs(parts.query)
        if path.startswith("/embed/claim/"):
            sheet = "sheet mode" if query.get("signin") == ["sheet"] else "no sheet mode"
            print(f"fake-publik: embedded sign-in page opened by {self.agent()} ({sheet})", flush=True)
            return self.send(200, EMBED_PAGE, "text/html")
        if path.startswith("/embed/done"):
            print(f"fake-publik: the sign-in reached /embed/done in {self.agent()}", flush=True)
            return self.send(200, DONE_PAGE, "text/html")
        if path == "/signin-popup":
            good = query.get("cb", [""])[0].endswith("://publik-signin-done") and len(query.get("n", [""])[0]) == 64
            print(f"fake-publik: the sign-in window /signin-popup opened by {self.agent()}"
                  f" ({'with' if good else 'WITHOUT'} the nonce and the cb address)", flush=True)
            return self.send(200, POPUP_PAGE, "text/html")
        if path == "/api/embed/oauth":
            nonce = query.get("nonce", [""])[0]
            with LOCK:
                kept = SESSIONS.get(nonce)
                ready = kept is not None and not kept[1] and time.time() - kept[0] >= 3
                if ready:
                    SESSIONS[nonce] = (kept[0], True)
            if ready:
                print(f"fake-publik: the session went to {self.agent()}", flush=True)
                return self.send(200, {"access_token": "ci-session"})
            return self.send(200, {"pending": True})
        if path.startswith("/not-the-popup"):
            print(f"fake-publik: WRONG page /not-the-popup opened by {self.agent()} (the app must refuse it)", flush=True)
            return self.send(200, "<!doctype html><h1>Not the sign-in window</h1>", "text/html")
        if path.startswith("/claim"):
            print(f"fake-publik: OLD claim page opened by {self.agent()} (the app must not open it)", flush=True)
            return self.send(200, "<!doctype html><h1>Old claim page</h1>", "text/html")
        if path.startswith("/api/v1/wallet"):
            with LOCK:
                claimed = STATE["claimed"]
            return self.send(200, {"claim_state": "claimed" if claimed else "anonymous",
                                   "claim_url": f"{BASE}/claim/{CODE}", "embed_url": f"{BASE}/embed/claim/{CODE}",
                                   "account": {"handle": "ci"} if claimed else None,
                                   "plan": {"kind": "none"}, "balance_micros": 0,
                                   "top_up_url": BASE + "/wallet"})
        if path.startswith("/health"):
            return self.send(200, {"ok": True})
        return self.send(404, {"error": {"type": "not_found", "message": "not found"}})

    def log_message(self, fmt, *args):
        print("fake-publik: " + (fmt % args), flush=True)


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
