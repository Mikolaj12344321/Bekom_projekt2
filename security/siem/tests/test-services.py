#!/usr/bin/env python3
"""Odbiór F14/F16: realne operacje usługowe, TLS przez JUMP, rzeczywiste zdarzenia."""
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[3]
EVIDENCE = ROOT / "evidence" / "bekom-27" / "siem-services"
PASSED = FAILED = 0


def docker(host, *cmd, user=None, timeout=90, check=True):
    args = ["docker", "exec"]
    if user:
        args += ["-u", user]
    r = subprocess.run(args + [host, *cmd], capture_output=True, text=True, timeout=timeout)
    if check and r.returncode:
        raise RuntimeError(f"{host}: {cmd[0]} rc={r.returncode}: {r.stderr.strip()[:500]}")
    return r


def report(label, ok):
    global PASSED, FAILED
    print(f"[{'PASS' if ok else 'FAIL'}] {label}", flush=True)
    PASSED += bool(ok)
    FAILED += not ok
    return ok


REQUEST = r"""
import http.client, socket, ssl, sys
port, path, cert = sys.argv[1:]
base = '/home/admin/.bekom-siem/'
ctx = ssl.create_default_context(cafile=base+'ca.crt')
if cert == 'yes':
    ctx.load_cert_chain(base+'admin01.crt', base+'admin01.key')
ctx.minimum_version=ssl.TLSVersion.TLSv1_2
try:
    with socket.create_connection(('127.0.0.1', int(port)), timeout=15) as s:
        with ctx.wrap_socket(s, server_hostname='siem01.bekom.test') as tls:
            tls.sendall(('GET '+path+' HTTP/1.1\r\nHost: siem01.bekom.test\r\nConnection: close\r\n\r\n').encode())
            res = http.client.HTTPResponse(tls)
            res.begin()
            print(res.status)
            print(res.read().decode())
except (ssl.SSLError, ConnectionResetError, http.client.RemoteDisconnected, BrokenPipeError) as e:
    if cert == 'no':
        print('TLS_REJECTED')
    else:
        raise
"""


def request(port, path, cert=True):
    result = docker("admin01", "python3", "-c", REQUEST, str(port), path,
                    "yes" if cert else "no", user="admin")
    status, _, body = result.stdout.partition("\n")
    return status, body


DENY = """
import socket, sys
with socket.socket() as s:
    s.settimeout(2)
    try: s.connect(('10.10.60.10', int(sys.argv[1])))
    except TimeoutError: print('DROP')
    except OSError as e: print('ERROR', e)
    else: print('ALLOW')
"""


CORRELATION = """
import socket, time
for _ in range(5):
    with socket.socket() as s:
        s.settimeout(0.6)
        s.bind(('10.10.30.11', 0))
        port=s.getsockname()[1]
        try: s.connect(('10.10.40.10', 5432))
        except TimeoutError: print(port, flush=True)
        else: raise RuntimeError('Unexpected DB connection')
"""


def main():
    if os.geteuid() != 0:
        raise RuntimeError("Uruchom make test-siem-services (sudo).")
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    token = "probe-" + uuid.uuid4().hex[:12]
    port = 19000 + secrets.randbelow(20000)
    sock = "/tmp/bekom-siem-" + token + ".sock"
    query = "/api/events?q=" + token
    tunnel = ["ssh", "-M", "-S", sock, "-f", "-N", "-o", "BatchMode=yes",
              "-o", "ExitOnForwardFailure=yes",
              "-L", f"127.0.0.1:{port}:10.10.60.10:443", "jump01"]
    docker("admin01", *tunnel, user="admin")
    try:
        status, page = request(port, "/")
        if not report("F14: HTTPS panel z ADMIN przez JUMP i mTLS", status == "200" and "SIEM-01" in page):
            raise RuntimeError("Panel niedostępny; nie można ocenić testów negatywnych.")
        status, _ = request(port, "/", cert=False)
        report("F14: klient bez certyfikatu odrzucony", status == "TLS_REJECTED")
        for host in ("pc01", "admin01", "scan01"):
            r = docker(host, "python3", "-c", DENY, "443")
            report(f"F14: {host} bezpośrednio TCP/443 DROP", r.stdout.strip() == "DROP")

        # Unikatowe zapytanie, aby ominąć cache DNS-02.
        r = docker("pc01", "dig", "+time=5", "+tries=1", token + ".bekom.test", "A", check=False)
        report("F16: rzeczywiste zapytanie DNS z PC-01", r.returncode == 0 and ("status: NXDOMAIN" in r.stdout or "status: NOERROR" in r.stdout))
        r = docker("pc01", "curl", "-fsS", "--connect-timeout", "6", "--max-time", "25",
                   "https://10.10.20.10/public?probe=" + token, check=False)
        report("F16: rzeczywiste żądanie HTTPS do WEB-01", r.returncode == 0)
        # Celowo pojedyncze błędne logowanie z unikatową nazwą, bez prawdziwych sekretów.
        r = docker("pc01", "smbclient", "//10.10.20.20/office", "-U", token + "%invalid",
                   "-m", "SMB3", "--option=client smb encrypt=required", "-c", "ls", check=False)
        report("F16: SMB odrzuca testowe logowanie", r.returncode != 0 and "NT_STATUS_LOGON_FAILURE" in (r.stdout + r.stderr))
        expected = {"dns01": ("10.10.10.10", "unbound:"),
                    "dns02": ("10.10.20.53", "unbound:"),
                    "web01": ("10.10.20.10", "nginx-access:"),
                    "shared01": ("10.10.20.20", "smbd:")}
        matches = {}
        deadline = time.monotonic() + 120
        while time.monotonic() < deadline:
            status, body = request(port, query)
            if status != "200":
                raise RuntimeError(f"Panel API: HTTP {status}")
            data = json.loads(body)
            for host, (ip, tag) in expected.items():
                lines = [line for line in data["hosts"] if f"[source_ip={ip}]" in line and tag in line and token in line.casefold()]
                if lines:
                    matches[host] = lines
            if len(matches) == len(expected):
                break
            time.sleep(3)
        for host in expected:
            report(f"F16: rzeczywisty log {host} widoczny w panelu", host in matches)
        (EVIDENCE / "host-events.json").write_text(json.dumps({"token": token, "matches": matches}, indent=2, ensure_ascii=False) + "\n")

        # Nowe pakiety, a nie odczyt wcześniejszych alertów.
        print("[INFO] 65 s na wygaśnięcie okna korelacji GREEN -> RED.", flush=True)
        time.sleep(65)
        ports = docker("pc02", "python3", "-c", CORRELATION).stdout.split()
        report("F15: pięć nowych blokad PC-02 -> DB-01", len(set(ports)) == 5 and all(p.isdigit() for p in ports))
        deadline = time.monotonic() + 120
        alerts = []
        firewall = []
        while time.monotonic() < deadline:
            status, body = request(port, "/api/events?q=10.10.30.11")
            if status != "200":
                raise RuntimeError(f"Panel API: HTTP {status}")
            data = json.loads(body)
            firewall = [line for line in data["firewall"] if "FW-INTERNAL DROP" in line and "DST=10.10.40.10 " in line and "DPT=5432 " in line and any("SPT="+p+" " in line for p in ports)]
            alerts = [a for a in data["alerts"] if str(a.get("rule", {}).get("id")) == "100110"
                      and any("SPT="+p+" " in (a.get("full_log") or "") for p in ports)]
            if alerts and all(any("SPT="+p+" " in l for l in firewall) for p in ports):
                break
            time.sleep(3)
        report("F15: panel zawiera wszystkie pięć świeżych zdarzeń NFLOG",
               len(ports)==5 and all(any("SPT="+p+" " in l for l in firewall) for p in ports))
        report("F14: panel prezentuje nowy rzeczywisty alert Wazuh 100110", bool(alerts))
        (EVIDENCE / "dashboard-alerts.json").write_text(json.dumps({"ports": ports, "firewall": firewall, "alerts": alerts}, indent=2, ensure_ascii=False) + "\n")
    finally:
        docker("admin01", "ssh", "-S", sock, "-O", "exit", "jump01", user="admin", check=False)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        report(f"Błąd wykonania: {exc}", False)
    print(f"\nPASSED: {PASSED}\nFAILED: {FAILED}\nTOTAL:  {PASSED+FAILED}")
    sys.exit(1 if FAILED else 0)
