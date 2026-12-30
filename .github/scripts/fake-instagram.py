#!/usr/bin/env python3
"""www.instagram.com for the UI tests on a runner: each address gives the model page
(ios/UITests/instagram-model.html). The app under test does not change. Its web view finds this server
because the workflow puts the name into /etc/hosts and a test certificate into the Simulator.
Usage: sudo fake-instagram.py <page.html> <certificate.pem> <key.pem> [<trouble file>]

The trouble file holds "<kind> <seconds> <any word>". From the first connection that comes with a new text in the
file, for so many seconds, each new connection gets the trouble; then the server answers again.
  silent     the connection opens and nothing more comes, also not later
  broken     the connection closes at once
  elsewhere  each page is a redirect to another site
"""
import os
import socket
import ssl
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAGE = open(sys.argv[1], "rb").read()
TROUBLE = sys.argv[4] if len(sys.argv) > 4 else ""


def log(*words):
    print(time.strftime("%H:%M:%S"), *words, flush=True)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.server.trouble() == "elsewhere":
            self.send_response(302)
            self.send_header("location", "https://example.com/")
            self.send_header("content-length", "0")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("content-type", "text/html; charset=utf-8")
        self.send_header("content-length", str(len(PAGE)))
        self.send_header("cache-control", "no-store")  # as Instagram: a page never comes from the cache of the phone
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, form, *args):
        log(self.headers.get("host"), form % args, "phone" if "Mobile/" in str(self.headers.get("user-agent")) else "")


class Server(ThreadingHTTPServer):
    address_family = socket.AF_INET6  # and IPv4: macOS maps it
    text, since, kept = "", 0.0, []

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()

    def trouble(self):
        text = open(TROUBLE).read().strip() if os.path.exists(TROUBLE) else ""
        if text != self.text:
            self.text, self.since = text, time.monotonic()
        kind, seconds = (text.split() + ["", "0"])[:2]
        return kind if time.monotonic() - self.since < float(seconds or 0) else ""

    def get_request(self):
        connection, address = super().get_request()
        kind = self.trouble()
        log("connection", address[1], kind or "ok")
        if kind == "silent":
            self.kept.append(connection)
        if kind in ("silent", "broken"):
            if kind == "broken":
                connection.close()
            raise OSError(kind)  # the server goes on with the next connection
        # The handshake belongs to the thread of the request, so a silent client stops nobody.
        return TLS.wrap_socket(connection, server_side=True, do_handshake_on_connect=False), address

    def handle_error(self, request, client_address):
        log("the phone left", client_address[1], repr(sys.exc_info()[1])[:80])


TLS = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
TLS.load_cert_chain(sys.argv[2], sys.argv[3])
if __name__ == "__main__":
    Server(("::", int(os.environ.get("PORT", 443))), Handler).serve_forever()
