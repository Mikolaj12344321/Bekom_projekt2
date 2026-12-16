#!/usr/bin/env python3

import json
import os
import signal
import ssl
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import psycopg2

LISTEN_HOST = os.environ.get("APP_LISTEN_HOST", "0.0.0.0")
LISTEN_PORT = int(os.environ.get("APP_LISTEN_PORT", "8443"))
CERT_FILE = os.environ.get("APP_TLS_CERT", "/etc/ssl/bekom-app/server.crt")
KEY_FILE = os.environ.get("APP_TLS_KEY", "/etc/ssl/bekom-app/server.key")
CA_FILE = os.environ.get("APP_TLS_CA", "/etc/ssl/bekom-app/ca.crt")

DB_HOST = os.environ.get("DB_HOST", "10.10.40.10")
DB_PORT = int(os.environ.get("DB_PORT", "5432"))
DB_NAME = os.environ.get("DB_NAME", "bekom")
DB_USER = os.environ.get("DB_USER", "app_reader")
DB_PASS_FILE = os.environ.get("DB_PASS_FILE", "/run/bekom-app/db_app_reader.pass")


def read_db_password() -> str:
    with open(DB_PASS_FILE, "r", encoding="utf-8") as fh:
        return fh.read().strip()


def fetch_records():
    password = read_db_password()
    conn = psycopg2.connect(
        host=DB_HOST,
        port=DB_PORT,
        dbname=DB_NAME,
        user=DB_USER,
        password=password,
        connect_timeout=3,
        sslmode="verify-full",
        sslrootcert=CA_FILE,
    )
    try:
        conn.set_session(readonly=True, autocommit=True)
        with conn.cursor() as cur:
            cur.execute(
                "SELECT id, code, title, classification "
                "FROM public.service_records ORDER BY id ASC LIMIT 10;"
            )
            rows = cur.fetchall()
            return [
                {
                    "id": row[0],
                    "code": row[1],
                    "title": row[2],
                    "classification": row[3],
                }
                for row in rows
            ]
    finally:
        conn.close()


class AppHandler(BaseHTTPRequestHandler):
    server_version = "BEKOM-APP"
    sys_version = ""

    def _send_json(self, status_code: int, payload: dict, head_only: bool = False):
        body = (json.dumps(payload, ensure_ascii=False) + "\n").encode("utf-8")
        self.send_response(status_code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        if not head_only:
            self.wfile.write(body)

    def do_HEAD(self):
        self._handle_request(head_only=True)

    def do_GET(self):
        self._handle_request(head_only=False)

    def _handle_request(self, head_only: bool):
        path = self.path.split("?", 1)[0].rstrip("/") or "/"
        if path == "/health":
            self._send_json(200, {"service": "app01", "status": "ok"}, head_only)
            return

        if path == "/app":
            try:
                records = fetch_records()
            except Exception as exc:
                sys.stderr.write(f"[APP-01] Blad odczytu z DB-01: {exc}\n")
                self._send_json(
                    503,
                    {"service": "app01", "error": "database_unavailable"},
                    head_only,
                )
                return

            self._send_json(
                200,
                {
                    "service": "app01",
                    "database": DB_NAME,
                    "db_user": DB_USER,
                    "count": len(records),
                    "records": records,
                },
                head_only,
            )
            return

        self._send_json(404, {"error": "not_found"}, head_only)

    def do_POST(self):
        self._send_json(405, {"error": "method_not_allowed"})

    def log_message(self, fmt, *args):
        sys.stdout.write(f"[APP-01] {self.address_string()} - {fmt % args}\n")
        sys.stdout.flush()


def main():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(certfile=CERT_FILE, keyfile=KEY_FILE)

    httpd = ThreadingHTTPServer((LISTEN_HOST, LISTEN_PORT), AppHandler)
    httpd.socket = ctx.wrap_socket(httpd.socket, server_side=True)

    def shutdown_handler(_signum, _frame):
        httpd.server_close()
        sys.exit(0)

    signal.signal(signal.SIGTERM, shutdown_handler)
    signal.signal(signal.SIGINT, shutdown_handler)

    sys.stdout.write(f"[APP-01] Nasluch HTTPS na {LISTEN_HOST}:{LISTEN_PORT}\n")
    sys.stdout.flush()
    httpd.serve_forever()


if __name__ == "__main__":
    main()
