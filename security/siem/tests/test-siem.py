#!/usr/bin/env python3
"""Smoke test dla BEKOM-11 (mTLS TCP/6514) i BEKOM-12 (korelacja GREEN->RED)."""

import argparse
import datetime
import socket
import ssl
import sys
import time
from pathlib import Path


def build_syslog(host: str, body: str) -> bytes:
    ts = datetime.datetime.now(datetime.timezone.utc).strftime("%b %e %H:%M:%S")
    line = f"<134>{ts} {host} bekom-fw: {body}\n"
    return line.encode("ascii")


def send_mtls(host: str, port: int, cert_dir: Path, lines: list[tuple[str, str]]) -> None:
    ctx = ssl.create_default_context(ssl.Purpose.SERVER_AUTH, cafile=str(cert_dir / "ca.crt"))
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.load_cert_chain(
        certfile=str(cert_dir / "test-client.crt"),
        keyfile=str(cert_dir / "test-client.key"),
    )
    with socket.create_connection((host, port), timeout=5) as raw:
        with ctx.wrap_socket(raw, server_hostname="siem01.bekom.test") as tls:
            for src_host, body in lines:
                tls.sendall(build_syslog(src_host, body))
                time.sleep(0.2)


def test_plaintext_rejected(host: str, port: int) -> None:
    with socket.create_connection((host, port), timeout=5) as raw:
        raw.settimeout(3)
        raw.sendall(build_syslog("fw-internal", "BEKOM FW-INTERNAL DROP IN=lan0.30 OUT=lan0.40 SRC=10.10.30.99 DST=10.10.40.10 PROTO=TCP SPT=1111 DPT=5432"))
        try:
            data = raw.recv(1024)
            if data:
                print("[FAIL] Serwer odpowiedzial na plaintext!")
                sys.exit(1)
        except (ConnectionResetError, TimeoutError, OSError):
            pass
    print("[OK] Wyslano probke plaintext (zweryfikuj, ze 10.10.30.99 NIE pojawilo sie w firewall.log)")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=6514)
    parser.add_argument("--certs", default=str(Path(__file__).resolve().parent.parent / "certs"))
    args = parser.parse_args()

    cert_dir = Path(args.certs)
    test_plaintext_rejected(args.host, args.port)

    messages: list[tuple[str, str]] = [
        # Podstawowy ALLOW i FW-EDGE
        ("fw-edge", "BEKOM FW-EDGE ALLOW IN=wan0 OUT=dmz0 SRC=192.0.2.100 DST=10.10.10.20 LEN=60 PROTO=TCP SPT=51234 DPT=443"),
        ("fw-edge", "BEKOM FW-EDGE DROP IN=wan0 OUT=dmz0 SRC=192.0.2.100 DST=10.10.40.10 LEN=60 PROTO=TCP SPT=51235 DPT=5432"),
        ("fw-internal", "BEKOM FW-INTERNAL ALLOW IN=lan0.30 OUT=lan0.40 SRC=10.10.30.20 DST=10.10.40.10 LEN=60 PROTO=TCP SPT=40001 DPT=5432"),
    ]

    # Scenariusz negatywny: 4 blokady GREEN->RED z PC-01 (10.10.30.10) -> BRAK alertu 100110
    for i in range(4):
        messages.append((
            "fw-internal",
            f"BEKOM FW-INTERNAL DROP IN=lan0.30 OUT=lan0.40 SRC=10.10.30.10 DST=10.10.40.10 LEN=60 PROTO=TCP SPT={41000+i} DPT=5432",
        ))

    # Scenariusz negatywny: 5 blokad BLUE->RED z WEB-01 (10.10.20.10) -> zly kierunek, BRAK alertu 100110
    for i in range(5):
        messages.append((
            "fw-internal",
            f"BEKOM FW-INTERNAL DROP IN=lan0.20 OUT=lan0.40 SRC=10.10.20.10 DST=10.10.40.10 LEN=60 PROTO=TCP SPT={42000+i} DPT=5432",
        ))

    # Scenariusz pozytywny: 5 blokad GREEN->RED z PC-02 (10.10.30.11) w <60s -> ALERT 100110
    for i in range(5):
        messages.append((
            "fw-internal",
            f"BEKOM FW-INTERNAL DROP IN=lan0.30 OUT=lan0.40 SRC=10.10.30.11 DST=10.10.40.10 LEN=60 PROTO=TCP SPT={43000+i} DPT=5432",
        ))

    send_mtls(args.host, args.port, cert_dir, messages)
    print(f"[OK] Wyslano {len(messages)} zdarzen mTLS.")
    print("Oczekiwany wynik w alerts.json: alert rule.id=100110 dla 10.10.30.11; BRAK 100110 dla 10.10.30.10 i 10.10.20.10.")


if __name__ == "__main__":
    main()