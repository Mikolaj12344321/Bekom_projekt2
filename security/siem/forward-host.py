#!/usr/bin/env python3
"""Wysyła rzeczywiste pliki logów jako RFC3164 po mTLS; bez agentów atrap."""
import argparse
import os
import socket
import ssl
import time
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("host", choices=("dns01", "dns02", "web01", "shared01"))
args = parser.parse_args()
root = Path("/run/bekom-siem")
sources = {
    "dns01": (("unbound", "/var/log/unbound/unbound.log"),),
    "dns02": (("unbound", "/var/log/unbound/unbound.log"),),
    "web01": (("nginx-access", "/var/log/nginx/access.log"), ("nginx-error", "/var/log/nginx/error.log")),
    "shared01": (("smbd", "/var/log/samba/smbd.log"),),
}[args.host] + (("sshd", "/var/log/sshd.log"),)
ctx = ssl.create_default_context(cafile=str(root / "ca.crt"))
ctx.minimum_version = ssl.TLSVersion.TLSv1_2
ctx.load_cert_chain(str(root / (args.host + ".crt")), str(root / (args.host + ".key")))


class Tail:
    def __init__(self, path):
        self.path = Path(path)
        self.stream = None

    def get(self):
        try:
            st = self.path.stat()
        except FileNotFoundError:
            return None
        if self.stream is None:
            self.stream = self.path.open("rb")
        # Odczytaj końcówkę starego pliku przed przejściem po rotacji.
        cur = os.fstat(self.stream.fileno())
        same = (cur.st_dev, cur.st_ino) == (st.st_dev, st.st_ino)
        if same and st.st_size < self.stream.tell():
            self.stream.seek(0)
        pos = self.stream.tell()
        line = self.stream.readline(8192)
        if line and (line.endswith(b"\n") or len(line) == 8192):
            return line
        if not same:
            self.stream.close()
            self.stream = self.path.open("rb")
            return line or None
        self.stream.seek(pos)
        return None


tails = [(tag, Tail(path)) for tag, path in sources]
conn = None
while True:
    active = False
    for tag, tail in tails:
        line = tail.get()
        if line is None:
            continue
        active = True
        stamp = time.strftime("%b %d %H:%M:%S")
        msg = line.decode("utf-8", "replace").strip().replace("\r", " ").replace("\n", " ").replace("\x00", "?")
        payload = f"<134>{stamp} {args.host} {tag}: {msg}\n".encode()
        # Zachowaj bieżącą linię do ponownego wysłania po reconnect.
        while True:
            try:
                if conn is None:
                    raw = socket.create_connection(("10.10.60.10", 6514), timeout=5)
                    try:
                        conn = ctx.wrap_socket(raw, server_hostname="siem01.bekom.test")
                    except BaseException:
                        raw.close()
                        raise
                conn.sendall(payload)
                break
            except (OSError, ssl.SSLError):
                if conn is not None:
                    conn.close()
                conn = None
                time.sleep(2)
    if not active:
        time.sleep(0.3)
