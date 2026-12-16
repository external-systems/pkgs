"""A stand-in for the Hetzner Cloud metadata service, for the VM test.

Serves one metadata document at /hetzner/v1/metadata, on one network
card only, so one test host can play the service on several networks.

Usage: fake-metadata.py <address> <card> <document>
"""

import http.server
import socket
import sys

address, card, document = sys.argv[1:4]


class Server(http.server.HTTPServer):
    address_family = socket.AF_INET6 if ":" in address else socket.AF_INET

    def server_bind(self) -> None:
        self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, card.encode())
        super().server_bind()


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        if self.path != "/hetzner/v1/metadata":
            self.send_error(404)
            return
        with open(document, "rb") as file:
            body = file.read()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


# A link-local IPv6 address needs the card as its scope.
bind = (address, 80, 0, socket.if_nametoindex(card)) if ":" in address else (address, 80)
Server(bind, Handler).serve_forever()
