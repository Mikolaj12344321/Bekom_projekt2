#!/usr/bin/env python3
"""Minimalny endpoint HTTPS F04: udostępnia tylko nazwę usługi i jej stan."""
import argparse
import json
import ssl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

parser = argparse.ArgumentParser()
parser.add_argument("name")
parser.add_argument("ip")
args = parser.parse_args()


class HealthHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/health":
            self.send_error(404)
            return
        data = json.dumps({"service": args.name, "status": "ok"}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)


server = ThreadingHTTPServer((args.ip, 8443), HealthHandler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.minimum_version = ssl.TLSVersion.TLSv1_2
context.load_cert_chain("/run/bekom-f04/server.crt", "/run/bekom-f04/server.key")
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
