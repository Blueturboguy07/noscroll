#!/usr/bin/env python3
"""www.instagram.com for the UI tests on a runner: each address gives the model page
(ios/UITests/instagram-model.html). The app under test does not change. Its web view finds this server
because the workflow puts the name into /etc/hosts and a test certificate into the Simulator.
Usage: sudo fake-instagram.py <page.html> <certificate.pem> <key.pem>
"""
import socket
import ssl
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAGE = open(sys.argv[1], "rb").read()


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("content-type", "text/html; charset=utf-8")
        self.send_header("content-length", str(len(PAGE)))
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, form, *args):
        print(self.headers.get("host"), form % args, flush=True)


class Server(ThreadingHTTPServer):
    address_family = socket.AF_INET6  # and IPv4: macOS maps it

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()

    def get_request(self):
        # The handshake belongs to the thread of the request, so a silent client stops nobody.
        connection, address = super().get_request()
        return TLS.wrap_socket(connection, server_side=True, do_handshake_on_connect=False), address


TLS = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
TLS.load_cert_chain(sys.argv[2], sys.argv[3])
Server(("::", 443), Handler).serve_forever()
