#!/usr/bin/env python3
"""Forwarder alertów rzeczywistych agentów; nie eksportuje kluczy ani treści FIM."""
import json
import os
from pathlib import Path
import socket
import ssl
import time

ROOT = Path("/run/bekom-siem")
ALERTS = Path("/var/ossec/logs/alerts/alerts.json")
ctx = ssl.create_default_context(cafile=str(ROOT / "ca.crt"))
ctx.minimum_version = ssl.TLSVersion.TLSv1_2
ctx.load_cert_chain(str(ROOT / "hids01.crt"), str(ROOT / "hids01.key"))

def project(alert):
    agent = alert.get("agent", {})
    rule = alert.get("rule", {})
    if agent.get("name") not in {"pc01", "pc02", "app01"}:
        return None
    syscheck = alert.get("syscheck") or {}
    level = int(rule.get("level", 0))
    if level < (3 if syscheck else 5):
        return None
    # Pełna treść FIM mogłaby zawierać dane wrażliwe; tylko metadane.
    data = alert.get("data") or {}
    return {
        "timestamp": alert.get("timestamp"), "id": alert.get("id"),
        "agent": {k: agent.get(k) for k in ("id", "name", "ip")},
        "rule": {k: rule.get(k) for k in ("id", "level", "description", "groups")},
        "syscheck": {k: syscheck.get(k) for k in ("path", "event", "sha256_before", "sha256_after")},
        "data": {k: data.get(k) for k in ("srcip", "srcuser", "dstuser")},
        "full_log": str(alert.get("full_log", ""))[:1800] if "sshd" in rule.get("groups", []) and not syscheck else None,
    }

def main():
    stream = conn = None
    while True:
        try:
            st = ALERTS.stat()
        except FileNotFoundError:
            time.sleep(1)
            continue
        if stream is None:
            stream = ALERTS.open("rb")
        cur = os.fstat(stream.fileno())
        same = (cur.st_ino, cur.st_dev) == (st.st_ino, st.st_dev)
        if same and st.st_size < stream.tell():
            stream.seek(0)
        pos = stream.tell()
        line = stream.readline()
        if not line.endswith(b"\n"):
            if not same:
                stream.close()
                stream = None
            else:
                stream.seek(pos)
            time.sleep(0.3)
            continue
        try:
            event = project(json.loads(line))
        except (ValueError, TypeError, AttributeError):
            continue
        if event is None:
            continue
        stamp = time.strftime("%b %d %H:%M:%S")
        message = json.dumps(event, ensure_ascii=True, separators=(",", ":"))
        packet = f"<134>{stamp} hids01 hids-alert: {message}\n".encode()
        while True:
            try:
                if conn is None:
                    with_raw = socket.create_connection(("10.10.60.10", 6514), timeout=5)
                    try:
                        conn = ctx.wrap_socket(with_raw, server_hostname="siem01.bekom.test")
                    except BaseException:
                        with_raw.close()
                        raise
                conn.sendall(packet)
                break
            except OSError:
                if conn is not None:
                    conn.close()
                conn = None
                time.sleep(2)

if __name__ == "__main__":
    main()
