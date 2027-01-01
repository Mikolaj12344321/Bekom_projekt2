#!/usr/bin/env python3
"""Odbiór rzeczywistego NIDS; bez wstrzykiwania logów lub zmian reguł produkcyjnych."""
import importlib.util
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
EVIDENCE = ROOT / "evidence" / "bekom-29"
TOKEN = "nids-" + uuid.uuid4().hex[:12]
PASSED = FAILED = 0
PROOFS = {}
DMZ = ("v-edge-dmz", "v-int-dmz", "v-dns01", "v-proxy01")
BLUE = ("v-web01", "v-shared01", "v-dns02", "v-int-core")


def run(args, *, check=True, timeout=60, input=None):
    r = subprocess.run(args, text=True, capture_output=True, timeout=timeout, input=input)
    if check and r.returncode:
        raise RuntimeError(f"{args[0]} rc={r.returncode}: {r.stderr.strip()[:500]}")
    return r


def docker(host, *cmd, user=None, check=True, timeout=60):
    return run(["docker", "exec"] + (["-u", user] if user else []) + [host, *cmd],
               check=check, timeout=timeout)


def report(label, ok):
    global PASSED, FAILED
    print(f"[{'PASS' if ok else 'FAIL'}] {label}", flush=True)
    PASSED += bool(ok)
    FAILED += not ok
    return ok


def require(label, ok):
    if not report(label, ok):
        raise RuntimeError("Przerwano test zależny od powyższego warunku.")


def wait(fn, seconds=100):
    end = time.monotonic() + seconds
    while True:
        value = fn()
        if value:
            return value
        if time.monotonic() >= end:
            return None
        time.sleep(2)


TAIL = """import sys
with open(sys.argv[1],'rb') as f:
    s=f.seek(0,2); off=max(0,s-int(sys.argv[2])); f.seek(off)
    if off: f.readline()
    sys.stdout.buffer.write(f.read())
"""


def tail(host, path, limit=2_000_000):
    r = docker(host, "python3", "-c", TAIL, path, str(limit), check=False)
    if r.returncode and "FileNotFoundError" not in r.stderr:
        raise RuntimeError(f"{host}: {r.stderr[:300]}")
    return r.stdout.splitlines()


def records():
    out = []
    for line in tail("nids01", "/var/log/suricata/eve.json"):
        try:
            event = json.loads(line)
            if isinstance(event, dict):
                out.append(event)
        except ValueError:
            pass
    return out


def parse_siem(lines):
    out = []
    for line in lines:
        prefix, sep, payload = line.partition("[source_ip=10.10.60.30]")
        if not sep or "nids-eve:" not in prefix:
            continue
        try:
            event = json.loads(payload)
            if isinstance(event, dict):
                out.append(event)
        except ValueError:
            pass
    return out


def received():
    return parse_siem(tail("siem01", "/var/log/bekom/nids.log"))


def key(e):
    return tuple(e.get(k) for k in ("timestamp", "flow_id", "in_iface", "event_type", "src_ip",
                                      "src_port", "dest_ip", "dest_port"))


def same_event(event, events):
    return next((e for e in events if key(event) == key(e) and
                 e.get("alert", {}).get("signature_id") == event.get("alert", {}).get("signature_id")), None)


def event_wait(label, predicate):
    e = wait(lambda: next((x for x in records() if predicate(x)), None))
    report(label, bool(e))
    if e:
        PROOFS[label] = e
    return e


def siem_wait(label, e):
    found = wait(lambda: same_event(e, received())) if e else None
    report(label, bool(found))
    if found:
        PROOFS[label] = found
    return found


SOCKET = """
import socket, sys
try:
    with socket.create_connection((sys.argv[1],int(sys.argv[2])), timeout=2): pass
except TimeoutError: print("DROP")
except OSError as exc: print("ERROR",exc)
else: print("ALLOW")
"""


def probe(host, ip, port):
    return docker(host, "python3", "-c", SOCKET, ip, str(port)).stdout.strip()


def mirror_check(ports, target, vlan=False):
    for p in ports:
        r = run(["tc", "filter", "show", "dev", p, "ingress", "pref", "29001"]).stdout
        if target not in r:
            return False
        if p == "v-int-core" and vlan and not re.search(r"vlan_id\s+20\b", r):
            return False
    return True


def mon_info(name):
    p = json.loads(docker("nids01", "ip", "-j", "addr", "show", "dev", name).stdout)[0]
    return not p["addr_info"] and {"UP", "PROMISC", "NOARP"} <= set(p["flags"])


def drop_counter(tap):
    s = run(["tc", "-s", "filter", "show", "dev", tap, "ingress", "pref", "1"]).stdout
    counters = re.findall(r"Sent\s+\d+\s+bytes\s+(\d+)\s+pkt", s)
    if "drop" not in s or not counters:
        raise RuntimeError(f"{tap}: brak licznika akcji drop")
    return sum(map(int, counters))


def reverse_block(i):
    tap = f"v-nids-tap{i}"
    # Port hosta nie należy do żadnego bridge'a. Ramka testowa EtherType
    # eksperymentalnego jest odrzucana jeszcze na ingress tego portu.
    if Path(f"/sys/class/net/{tap}/master").exists():
        return False
    before = drop_counter(tap)
    docker("nids01", "python3", "-c", r"""
import socket, sys
iface=sys.argv[1]
src=bytes.fromhex(open('/sys/class/net/'+iface+'/address').read().strip().replace(':',''))
frame=b'\xff'*6+src+b'\x88\xb5'+b'BEKOM-NIDS-TAP-TEST'.ljust(46,b'\0')
with socket.socket(socket.AF_PACKET,socket.SOCK_RAW) as s:
    s.bind((iface,0)); s.send(frame)
""", f"mon{i}")
    return bool(wait(lambda: drop_counter(tap) > before, 8))


def green_not_mirrored():
    # Sprawdzamy rzeczywisty ruch w VLAN 30, który nie może trafić na TAP BLUE.
    proc = subprocess.Popen(["docker", "exec", "nids01", "timeout", "12",
                             "tcpdump", "-n", "-i", "mon1", "-c", "1",
                             "icmp and src host 10.10.30.10 and dst host 10.10.30.11"],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        # tcpdump musi mieć czas na otwarcie gniazda przed pingiem.
        time.sleep(3)
        ping = docker("pc01", "ping", "-c", "2", "-W", "2", "10.10.30.11", check=False)
        out, err = proc.communicate(timeout=18)
        return ping.returncode == 0 and proc.returncode == 124 and "listening on mon1" in err and not out.strip()
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.communicate()


# Jedna ramka SYN w autoryzowanym, izolowanym labie z rzeczywistego
# interfejsu WEB-01. Symulujemy przejęty host (root); nie otwieramy
# połączenia i nie zmieniamy ani omijamy reguł FW-INTERNAL.
# AF_PACKET jest potrzebny, ponieważ zwykły socket zatrzymałby firewall hosta,
# zanim pakiet dotarłby do monitorowanego bridge'a.
SYN = r"""
import socket, struct, sys, secrets
def cksum(b):
    if len(b)%2: b+=b'\0'
    n=sum(struct.unpack('!%dH'%(len(b)//2),b))
    while n>>16: n=(n&0xffff)+(n>>16)
    return (~n)&0xffff
src=socket.inet_aton('10.10.20.10')
dst=socket.inet_aton('10.10.40.10')
sport=int(sys.argv[1]); dmac=bytes.fromhex(sys.argv[2].replace(':',''))
smac=bytes.fromhex(open('/sys/class/net/eth0/address').read().strip().replace(':',''))
tcp=struct.pack('!HHIIBBHHH',sport,5432,secrets.randbits(32),0,0x50,2,64240,0,0)
cs=cksum(src+dst+struct.pack('!BBH',0,6,len(tcp))+tcp)
tcp=tcp[:16]+struct.pack('!H',cs)+tcp[18:]
ip=struct.pack('!BBHHHBBH4s4s',0x45,0,40,secrets.randbelow(65536),0,64,6,0,src,dst)
ip=ip[:10]+struct.pack('!H',cksum(ip))+ip[12:]
with socket.socket(socket.AF_PACKET,socket.SOCK_RAW) as s:
    s.bind(('eth0',0)); s.send(dmac+smac+b'\x08\x00'+ip+tcp)
"""


def syn(port):
    mac = docker("fw-internal", "cat", "/sys/class/net/lan0.20/address").stdout.strip()
    docker("web01", "python3", "-c", SYN, str(port), mac)


def alert_pred(port):
    return lambda e: (
        e.get("in_iface") == "mon1" and e.get("event_type") == "alert"
        and e.get("src_ip") == "10.10.20.10" and e.get("dest_ip") == "10.10.40.10"
        and e.get("src_port") == port and e.get("dest_port") == 5432
        and e.get("alert", {}).get("signature_id") == 900004)


def flask_tls(port=None):
    args = ["curl", "-fsS", "--cacert", "/run/bekom-pki/ca.crt",
            "--connect-timeout", "6", "--max-time", "25", "-o", "/dev/null"]
    if port:
        args += ["--local-port", str(port)]
    return docker("proxy01", *args, "--resolve", "web01.bekom.test:443:10.10.20.10", "https://web01.bekom.test/public", check=False, timeout=40).returncode == 0


def outage(port):
    pid = docker_pid()
    ns = ["nsenter", "-t", pid, "-n"]
    table = "bekom_nids_test_outage"
    # Nie zatrzymujemy wspólnego SIEM ani innych eksporterów.
    r = run(ns + ["nft", "list", "table", "inet", table], check=False)
    if r.returncode == 0:
        raise RuntimeError("Konflikt tabeli testowej – odmowa nadpisania")
    run(ns + ["nft", "-f", "-"], input=f"""table inet {table} {{
        chain output {{
            type filter hook output priority -50; policy accept;
            ip daddr 10.10.60.10 tcp dport 6514 reject with tcp reset
        }}
    }}\n""")
    try:
        # Zamknięcie starego socketu zapobiega pozornemu sukcesowi send()
        # do bufora TCP podczas przerwy. Dotyczy wyłącznie NIDS->SIEM.
        run(ns + ["ss", "-K", "-t", "dst", "10.10.60.10", "dport", "=", ":6514"])
        syn(port)
        event = event_wait("NIDS-T6: nowy alert w czasie przerwy łącza", alert_pred(port))
        time.sleep(4)
        report("NIDS-T6: alert nie dotarł do SIEM podczas przerwy",
               bool(event) and not same_event(event, received()))
    finally:
        run(ns + ["nft", "delete", "table", "inet", table])
    return event, siem_wait("NIDS-T6: zakolejkowany alert dotarł po przywróceniu łącza", event)


def docker_pid():
    p = run(["docker", "inspect", "-f", "{{.State.Pid}}", "nids01"]).stdout.strip()
    if not p.isdigit() or int(p) <= 0:
        raise RuntimeError("NIDS-01 nie działa")
    return p


def panel_check(queries):
    spec = importlib.util.spec_from_file_location("siem_test", ROOT / "security/siem/tests/test-services.py")
    siem = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(siem)
    port = 19000 + secrets.randbelow(20000)
    sock = "/tmp/bekom-" + TOKEN + ".sock"
    docker("admin01", "ssh", "-M", "-S", sock, "-f", "-N", "-o", "BatchMode=yes",
           "-o", "ExitOnForwardFailure=yes", "-L", f"127.0.0.1:{port}:10.10.60.10:443",
           "jump01", user="admin")
    try:
        if any(e is None for _, e in queries):
            return False
        result = []
        for q, e in queries:
            code, body = siem.request(port, "/api/events?q=" + q)
            if code != "200":
                return False
            found = same_event(e, parse_siem(json.loads(body)["nids"]))
            if not found:
                return False
            result.append(found)
        PROOFS["panel-NIDS"] = result
        return True
    finally:
        docker("admin01", "ssh", "-S", sock, "-O", "exit", "jump01", user="admin", check=False)


def main():
    if os.geteuid():
        raise RuntimeError("Uruchom make test-nids.")
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    versions = docker("nids01", "suricata", "-V").stdout
    hashes = docker("nids01", "sha256sum", "-c", "/opt/bekom-nids/rules.sha256").stdout
    (EVIDENCE / "sensor-version-rules.txt").write_text(versions + hashes)
    require("NIDS: proces Suricata nie działa jako root",
            docker("nids01", "pgrep", "-u", "suricata", "-x", "suricata|Suricata-Main", check=False).returncode == 0)
    report("NIDS: ET Open i lokalne reguły - kontrola skrótów", hashes.count("OK") == 2)
    for mon in ("mon0", "mon1"):
        report(f"NIDS-T3: {mon} bez IP, UP/PROMISC/NOARP", mon_info(mon))
    routes = docker("nids01", "ip", "-4", "route").stdout
    fwd = docker("nids01", "cat", "/proc/sys/net/ipv4/ip_forward").stdout.strip()
    report("NIDS-T4: ip_forward=0, brak tras przez TAP", fwd == "0" and not re.search(r"\bmon[01]\b", routes))
    report("NIDS: mirroring YELLOW", mirror_check(DMZ, "v-nids-tap0"))
    report("NIDS: mirroring BLUE, na trunku wyłącznie VLAN 20", mirror_check(BLUE, "v-nids-tap1", True))
    ssh = docker("admin01", "ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=20", "10.10.60.30",
                 "id -un", user="admin", check=False)
    require("F13: SSH do NIDS przez JUMP", ssh.returncode == 0 and ssh.stdout.strip() == "admin")
    report("F99: PC-01 -> NIDS SSH DROP", probe("pc01", "10.10.60.30", 22) == "DROP")
    require("F16: NIDS -> SIEM TCP/6514 ALLOW", probe("nids01", "10.10.60.10", 6514) == "ALLOW")
    report("F99: SCAN -> SIEM TCP/6514 DROP", probe("scan01", "10.10.60.10", 6514) == "DROP")
    for i in (0, 1):
        report(f"NIDS-T3: mon{i} nadawanie L2 blokowane przez hosta", reverse_block(i))
    report("NIDS-T3: rzeczywisty ruch GREEN nie widnieje na mon1", green_not_mirrored())

    q = TOKEN + ".bekom.test"
    dns = docker("pc01", "dig", "+time=5", "+tries=1", q, "A", check=False)
    require("NIDS-T1: rzeczywiste zapytanie DNS do hierarchii",
            dns.returncode == 0 and ("status: NXDOMAIN" in dns.stdout or "status: NOERROR" in dns.stdout))
    def dns_pred(mon):
        return lambda e: e.get("in_iface") == mon and e.get("event_type") == "dns" and (
            e.get("src_ip"), e.get("dest_ip")) == ("10.10.20.53", "10.10.10.10") and q in json.dumps(e).lower()
    d0 = event_wait("NIDS-T1: DNS-02 -> DNS-01 w EVE mon0", dns_pred("mon0"))
    d1 = event_wait("NIDS-T1: DNS-02 -> DNS-01 w EVE mon1", dns_pred("mon1"))
    dsiem = siem_wait("NIDS-T1: świeże DNS mon0 w SIEM po mTLS", d0)

    tls_port = 40000 + secrets.randbelow(10000)
    require("NIDS-T5: rzeczywiste HTTPS PROXY -> WEB", flask_tls(tls_port))
    def tls_pred(mon):
        return lambda e: e.get("in_iface") == mon and e.get("event_type") == "tls" and (
            e.get("src_ip"), e.get("dest_ip"), e.get("src_port"), e.get("dest_port")
        ) == ("10.10.10.20", "10.10.20.10", tls_port, 443) and bool(e.get("tls"))
    t0 = event_wait("NIDS-T5: metadane TLS mon0", tls_pred("mon0"))
    t1 = event_wait("NIDS-T5: metadane TLS mon1", tls_pred("mon1"))
    tsiem = siem_wait("NIDS-T5: świeże metadane TLS w SIEM", t1)

    port = 50000 + secrets.randbelow(5000)
    syn(port)
    a = event_wait("NIDS-T2: rzeczywisty SYN WEB -> DB uruchomił SID 900004", alert_pred(port))
    fw = wait(lambda: next((l for l in tail("siem01", "/var/log/bekom/firewall.log")
                           if "BEKOM FW-INTERNAL DROP" in l and "SRC=10.10.20.10 " in l
                           and "DST=10.10.40.10 " in l and f"SPT={port} " in l and "DPT=5432 " in l), None))
    report("NIDS-T2: ten sam SYN został zablokowany przez FW-INTERNAL", bool(fw))
    if fw:
        PROOFS["firewall-drop"] = fw
    asiem = siem_wait("NIDS-T2: świeży SID 900004 w SIEM", a)

    outage_port = 55000 + secrets.randbelow(5000)
    o, osiem = outage(outage_port)
    report("F14/F16: DNS, TLS i oba alerty dostępne przez panel mTLS",
           panel_check([(q, dsiem), (str(tls_port), tsiem), (str(port), asiem), (str(outage_port), osiem)]))

    # Awaria silnika detekcji nie może zatrzymać ruchu legalnego.
    engine_pid = docker("nids01", "pgrep", "-u", "suricata", "-x", "suricata|Suricata-Main").stdout.split()[0]
    docker("nids01", "kill", "-STOP", engine_pid)
    try:
        report("NIDS-T4: HTTPS działa podczas wstrzymania silnika IDS", flask_tls())
    finally:
        docker("nids01", "kill", "-CONT", engine_pid)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        report(f"Błąd wykonania: {exc}", False)
    finally:
        EVIDENCE.mkdir(parents=True, exist_ok=True)
        (EVIDENCE / "nids-proof.json").write_text(json.dumps(PROOFS, indent=2, ensure_ascii=False) + "\n")
        print(f"\nPASSED: {PASSED}\nFAILED: {FAILED}\nTOTAL:  {PASSED+FAILED}")
    sys.exit(1 if FAILED else 0)
