#!/usr/bin/env python3
"""Odbiór BEKOM-26 na działającym laboratorium, bez symulacji logów pozytywnych."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[3]
EVIDENCE = ROOT / "evidence" / "bekom-26"
MANAGER = "bekom-wazuh-manager"
PASSED = FAILED = 0


def docker(host, *cmd, data=None, timeout=60, check=True):
    args = ["docker", "exec"]
    if data is not None:
        args += ["-i"]
    result = subprocess.run(
        args + [host, *cmd], input=data, text=True,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout,
    )
    if check and result.returncode:
        raise RuntimeError(f"{host}: {cmd[0]} rc={result.returncode}: {result.stderr.strip()}")
    return result


def report(label, ok):
    global PASSED, FAILED
    print(f"[{'PASS' if ok else 'FAIL'}] {label}", flush=True)
    PASSED += bool(ok)
    FAILED += not ok
    return ok


def read_log():
    return docker("siem01", "cat", "/var/log/bekom/firewall.log").stdout.splitlines()


def read_alerts():
    return docker(MANAGER, "sh", "-ec",
                  'FILE=/var/ossec/logs/alerts/alerts.json; if [ -f "$FILE" ]; then cat "$FILE"; fi'
                  ).stdout.splitlines()


def parse_alerts(lines):
    out = []
    for line in lines:
        try:
            event = json.loads(line)
            if isinstance(event, dict):
                out.append(event)
        except json.JSONDecodeError:
            pass  # ostatnia linia może być właśnie zapisywana
    return out


def rule(alert):
    return str(alert.get("rule", {}).get("id", ""))


def probe(host, source, dest, port, allow):
    # Nowy port źródłowy dla każdego testu. Czas <1s dla DROP, aby
    # nie liczyć retransmisji SYN jako oddzielnych prób połączenia.
    result = docker(
        host, "python3", "-c", """
import socket, sys
src,dst,port,allow=sys.argv[1:]
with socket.socket(socket.AF_INET,socket.SOCK_STREAM) as s:
    s.settimeout(4 if allow == '1' else 0.6)
    s.bind((src,0))
    print(s.getsockname()[1],flush=True)
    try:
        s.connect((dst,int(port)))
    except TimeoutError:
        sys.exit(1 if allow == '1' else 0)
    except OSError as e:
        print(e,file=sys.stderr)
        sys.exit(2)
    else:
        sys.exit(0 if allow == '1' else 1)
""", source, dest, str(port), "1" if allow else "0", check=False,
    )
    if not result.stdout.strip().isdigit():
        raise RuntimeError(f"{host}: nie udało się utworzyć rzeczywistej próby TCP: {result.stderr}")
    return result.returncode == 0, int(result.stdout.strip())


def matches(line, event):
    fw, action, src, dst, sport, dport = event
    return (
        f"BEKOM {fw} {action} " in line
        and f"SRC={src} " in line and f"DST={dst} " in line
        and "PROTO=TCP " in line and f"SPT={sport} " in line
        and re.search(rf"\bDPT={dport}(?:\s|$)", line) is not None
    )


def main():
    if os.geteuid() != 0:
        raise RuntimeError("Uruchom make test-siem (sudo).")
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    for host in ("siem01", MANAGER, "fw-edge", "fw-internal", "pc01", "pc02", "web01", "db01", "remote01"):
        subprocess.run(["docker", "exec", host, "true"], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # Odbiór pełny wymaga działającego WAN/VPN i usług docelowych.
    report("DB-01: rzeczywisty port TCP/5432", probe("db01", "127.0.0.1", "127.0.0.1", 5432, True)[0])
    report("WEB-01: rzeczywisty port TCP/443", probe("web01", "127.0.0.1", "127.0.0.1", 443, True)[0])
    # Poprzedni healthcheck może generować ICMP GREEN -> RED.
    # Odczekanie całego okna korelacji pozwala zweryfikować próg 4/5.
    print("[INFO] 65 s na wygaśnięcie poprzednich zdarzeń w oknie korelacji.", flush=True)
    time.sleep(65)
    log_offset = len(read_log())
    alert_offset = len(read_alerts())

    events = []
    def test(label, host, src, dest, port, allow, fw, logged_dest=None):
        ok, sport = probe(host, src, dest, port, allow)
        report(label, ok)
        events.append((fw, "ALLOW" if allow else "DROP", src, logged_dest or dest, sport, port))

    test("FW-INTERNAL: PC-01 -> WEB-01 TCP/443 ALLOW", "pc01", "10.10.30.10", "10.10.20.10", 443, True, "FW-INTERNAL")
    test("FW-EDGE: WAN -> DNAT PROXY-01 TCP/443 ALLOW", "remote01", "192.0.2.40", "192.0.2.10", 443, True, "FW-EDGE", "10.10.10.20")
    test("FW-EDGE: WAN -> FW-EDGE TCP/22 DROP", "remote01", "192.0.2.40", "192.0.2.10", 22, False, "FW-EDGE")

    for i in range(4):
        test(f"PC-01 -> DB-01 DROP ({i+1}/4)", "pc01", "10.10.30.10", "10.10.40.10", 5432, False, "FW-INTERNAL")
    for i in range(5):
        test(f"PC-02 -> DB-01 DROP ({i+1}/5)", "pc02", "10.10.30.11", "10.10.40.10", 5432, False, "FW-INTERNAL")

    # Próbki NEGATYWNE: nie są dowodem odbioru logów NFLOG.
    # Z tego samego uprawnionego adresu firewall próbuje bez klienta mTLS.
    token = "BEKOM-REJECT-" + uuid.uuid4().hex
    marker = f"<134>Jan  1 00:00:00 fw-edge bekom-fw: BEKOM FW-EDGE DROP {token}\n"
    try:
        no_cert = docker("fw-edge", "openssl", "s_client", "-quiet", "-tls1_2",
                         "-connect", "10.10.60.10:6514",
                         "-CAfile", "/run/bekom-siem/ca.crt",
                         "-verify_hostname", "siem01.bekom.test", "-verify_return_error",
                         data=marker, timeout=12, check=False)
        report("TLS bez certyfikatu klienta odrzucony", no_cert.returncode != 0)
    except subprocess.TimeoutExpired:
        report("TLS bez certyfikatu klienta odrzucony", False)
    try:
        docker("fw-edge", "nc", "-w", "2", "10.10.60.10", "6514",
               data=marker, check=False, timeout=5)
    except subprocess.TimeoutExpired:
        pass

    print("[INFO] Oczekiwanie na rzeczywiste logi i alerty Wazuh (maks. 90 s).", flush=True)
    deadline = time.monotonic() + 90
    while True:
        lines = read_log()[log_offset:]
        alerts = parse_alerts(read_alerts()[alert_offset:])
        matched = [any(matches(line, event) for line in lines) for event in events]
        corr = [a for a in alerts if rule(a) == "100110"]
        hit = any(any(matches(str(a.get("full_log", "")), e)
                      for e in events if e[2] == "10.10.30.11" and e[1] == "DROP") for a in corr)
        if all(matched) and hit:
            # Jeszcze chwila na przetworzenie zdarzeń negatywnych.
            time.sleep(5)
            lines = read_log()[log_offset:]
            alerts = parse_alerts(read_alerts()[alert_offset:])
            break
        if time.monotonic() >= deadline:
            break
        time.sleep(3)

    for event in events:
        report(f"NFLOG -> mTLS -> SIEM: {event[0]} {event[1]} {event[2]}:{event[4]} -> {event[3]}:{event[5]}",
               any(matches(line, event) for line in lines))
    for ident, event in (("100101", events[0]), ("100102", events[2])):
        report(f"Wazuh: reguła {ident} rozpoznaje rzeczywisty log",
               any(rule(a) == ident and matches(str(a.get("full_log", "")), event) for a in alerts))
    corr = [a for a in alerts if rule(a) == "100110"]
    report("Wazuh: 100110, korelacja 5 DROP z PC-02",
           any(any(matches(str(a.get("full_log","")), e) for e in events
                   if e[2] == "10.10.30.11" and e[1] == "DROP") for a in corr))
    report("Wazuh: brak 100110 dla czterech DROP z PC-01",
           not any(a.get("data", {}).get("srcip") == "10.10.30.10"
                   or "SRC=10.10.30.10 " in str(a.get("full_log", "")) for a in corr)
           and all(any(matches(line, e) for line in lines) for e in events
                   if e[2] == "10.10.30.10" and e[1] == "DROP"))
    report("Brak próbki bez uwierzytelnienia w logu SIEM", not any(token in line for line in lines))

    # Tylko nowe zdarzenia z bieżącego testu, bez prywatnych kluczy i haseł.
    selected = [line for line in lines if any(matches(line, e) for e in events)]
    relevant_alerts = [a for a in alerts if any(matches(str(a.get("full_log","")), e) for e in events)]
    (EVIDENCE / "firewall-events.txt").write_text("\n".join(selected) + "\n")
    (EVIDENCE / "wazuh-alerts.jsonl").write_text("".join(json.dumps(a, ensure_ascii=False) + "\n" for a in relevant_alerts))
    (EVIDENCE / "probes.json").write_text(json.dumps(events, indent=2) + "\n")
    print(f"\nPASSED: {PASSED}\nFAILED: {FAILED}\nTOTAL:  {PASSED+FAILED}", flush=True)
    sys.exit(1 if FAILED else 0)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.SubprocessError) as e:
        print(f"[ERROR] {e}", file=sys.stderr)
        sys.exit(1)
