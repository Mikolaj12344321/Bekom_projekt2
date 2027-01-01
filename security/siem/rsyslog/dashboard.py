#!/usr/bin/env python3
"""Mały panel PoC: wyszukiwanie rzeczywistych logów i alertów Wazuh, mTLS."""
import html
import json
import os
import pwd
import ssl
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

LOG_DIR = Path("/var/log/bekom")
ALERT_DIR = Path("/var/log/wazuh-alerts")
ALERT_FILE = ALERT_DIR / "alerts.json"


def tail(path):
    try:
        with path.open("rb") as f:
            size = f.seek(0, 2)
            offset = max(size - 2_000_000, 0)
            f.seek(offset)
            if offset:
                f.readline()
            return f.read().decode("utf-8", "replace").splitlines()
    except FileNotFoundError:
        return []


def events(q):
    q = q.casefold()
    output = {}
    for kind, path in (("firewall", LOG_DIR / "firewall.log"), ("hosts", LOG_DIR / "hosts.log"), ("hids", LOG_DIR / "hids.log"), ("nids", LOG_DIR / "nids.log")):
        output[kind] = [line for line in tail(path) if q in line.casefold()][-100:]
    alerts = []
    for line in tail(ALERT_FILE):
        try:
            alert = json.loads(line)
            rule = str(alert.get("rule", {}).get("id", ""))
            if rule not in {"100100", "100101", "100102", "100103", "100110"} or q not in line.casefold():
                continue
            alerts.append({"timestamp": alert.get("timestamp"), "rule": alert.get("rule"), "data": alert.get("data"), "full_log": alert.get("full_log")})
        except (ValueError, AttributeError):
            continue
    output["alerts"] = alerts[-100:]
    return output


def render(q, data):
    esc = html.escape
    sections = []
    for kind, title in (("alerts", "Alerty korelacyjne Wazuh"), ("firewall", "Zdarzenia firewalli"), ("hosts", "Logi DNS i usług"), ("hids", "Alerty HIDS"), ("nids", "Zdarzenia Suricata (NIDS)")):
        records = data[kind]
        lines = []
        for record in reversed(records):
            value = record if isinstance(record, str) else json.dumps(record, ensure_ascii=False)
            lines.append("<li><code>" + esc(value) + "</code></li>")
        sections.append(f"<section><h2>{title} ({len(records)})</h2><ul>{''.join(lines) or '<li>Brak dopasowań.</li>'}</ul></section>")
    return f"""<!doctype html><html lang="pl"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>BEKOM - SIEM</title>
<style>body{{font:16px system-ui;margin:0;background:#111827;color:#e5e7eb}}main{{max-width:1180px;margin:auto;padding:32px}}h1{{font-size:30px}}section{{background:#1f2937;padding:20px;margin-top:18px;border-radius:10px}}li{{margin:8px 0;overflow-wrap:anywhere}}input,button{{font:inherit;padding:12px;border-radius:5px;border:0}}input{{width:min(65%,500px)}}button{{background:#67e8f9;color:#111827}}ul{{padding-left:20px}}p{{color:#cbd5e1}}</style>
<main><h1>SIEM-01 · BEKOM</h1><p>Ostatnie zdarzenia NFLOG, logi usług, alerty HIDS, zdarzenia NIDS i alerty korelacyjne. Dostęp wyłącznie przez bastion z certyfikatem administratora.</p>
<form action="/" method="get"><label for="q">Szukaj w logach</label> <input id="q" name="q" maxlength="160" value="{esc(q, quote=True)}" placeholder="Adres IP, reguła, nazwa hosta"><button>Szukaj</button></form>
<p>Zakres: ostatnie 2 MB z każdego pliku, maksymalnie 100 dopasowań na źródło.</p>{''.join(sections)}</main></html>"""


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        cert = self.connection.getpeercert()
        common_names = [value for part in cert.get("subject", ()) for key, value in part if key == "commonName"]
        if common_names != ["admin01.bekom.test"]:
            self.send_error(403)
            return
        parsed = urlsplit(self.path)
        if parsed.path not in ("/", "/api/events"):
            self.send_error(404)
            return
        q = parse_qs(parsed.query).get("q", [""])[0][:160]
        try:
            data = events(q)
        except OSError:
            self.send_error(503, "Event storage unavailable")
            return
        is_api = parsed.path == "/api/events"
        content = (json.dumps(data, ensure_ascii=False) if is_api else render(q, data)).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json; charset=utf-8" if is_api else "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(content)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, fmt, *args):
        pass


class Server(ThreadingHTTPServer):
    daemon_threads = True
    def get_request(self):
        conn, addr = super().get_request()
        conn.settimeout(8)
        try:
            return ctx.wrap_socket(conn, server_side=True), addr
        except (OSError, ssl.SSLError):
            conn.close()
            raise


if __name__ == "__main__":
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain("/etc/rsyslog-certs/siem01.crt", "/etc/rsyslog-certs/siem01.key")
    ctx.load_verify_locations("/etc/rsyslog-certs/ca.crt")
    ctx.verify_mode = ssl.CERT_REQUIRED
    server = Server(("10.10.60.10", 443), Handler)
    # Odczyt wolumenu alertów tylko przez grupę, bez uprawnień root.
    nobody = pwd.getpwnam("nobody")
    groups = {ALERT_DIR.stat().st_gid}
    if ALERT_FILE.exists():
        groups.add(ALERT_FILE.stat().st_gid)
    os.setgroups(sorted(groups))
    os.setgid(nobody.pw_gid)
    os.setuid(nobody.pw_uid)
    # Nie ogłaszaj gotowości, dopóki dostęp do rzeczywistych plików
    # nie zostanie sprawdzony z docelowymi uprawnieniami procesu.
    events("")
    print("BEKOM-DASHBOARD-READY", flush=True)
    server.serve_forever()
