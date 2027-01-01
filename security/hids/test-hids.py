#!/usr/bin/env python3
"""Odbiór rzeczywistych agentów HIDS; każde zdarzenie ma unikatowy identyfikator."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
EVIDENCE = ROOT / "evidence" / "bekom-28"
HOSTS = {"pc01": "10.10.30.10", "pc02": "10.10.30.11", "app01": "10.10.30.20"}
TOKEN = "hids-" + uuid.uuid4().hex[:12]
PASSED = FAILED = 0

def docker(host, *cmd, user=None, check=True, timeout=90):
    args = ["docker", "exec"]
    if user:
        args += ["-u", user]
    r = subprocess.run(args + [host, *cmd], capture_output=True, text=True, timeout=timeout)
    if check and r.returncode:
        raise RuntimeError(f"{host}: {cmd[0]} rc={r.returncode}: {r.stderr.strip()[:500]}")
    return r

def report(label, result):
    global PASSED, FAILED
    print(f"[{'PASS' if result else 'FAIL'}] {label}", flush=True)
    PASSED += bool(result)
    FAILED += not result
    return result

def wait(fn, seconds=120):
    deadline = time.monotonic() + seconds
    while True:
        result = fn()
        if result:
            return result
        if time.monotonic() >= deadline:
            return None
        time.sleep(2)

SOCKET = r"""
import socket, sys
try:
    with socket.create_connection((sys.argv[1],int(sys.argv[2])), timeout=2): pass
except TimeoutError: print("DROP")
except OSError as exc: print("ERROR",exc)
else: print("ALLOW")
"""
def probe(host, ip, port):
    return docker(host, "python3", "-c", SOCKET, ip, str(port)).stdout.strip()

def load_alerts():
    data = docker("hids01", "sh", "-ec",
                  'test ! -f /var/ossec/logs/alerts/alerts.json || tail -n 10000 /var/ossec/logs/alerts/alerts.json').stdout
    out = []
    for line in data.splitlines():
        try:
            event = json.loads(line)
            if isinstance(event, dict):
                out.append(event)
        except ValueError:
            pass
    return out

def fim(host, path, action, sha):
    return next((e for e in load_alerts()
                 if (e.get("agent") or {}).get("name") == host
                 and (e.get("syscheck") or {}).get("path") == path
                 and (e.get("syscheck") or {}).get("event") == action
                 and (e.get("syscheck") or {}).get("sha256_after") == sha), None)

def ssh_alert():
    return next((e for e in load_alerts()
                 if (e.get("agent") or {}).get("name") == "app01"
                 and "sshd" in (e.get("rule") or {}).get("groups", [])
                 and int((e.get("rule") or {}).get("level", 0)) >= 5
                 and TOKEN in str(e.get("full_log", ""))), None)

def main():
    if os.geteuid():
        raise RuntimeError("Uruchom make test-hids")
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    status = docker("hids01", "/var/ossec/bin/agent_control", "-lc").stdout
    (EVIDENCE / "agents.txt").write_text(status)
    for host in HOSTS:
        report(f"HIDS-T1: {host} aktywny", any(f"Name: {host}," in l and "Active" in l for l in status.splitlines()))
        for port in (1514,1515):
            report(f"F17: {host} -> HIDS TCP/{port} ALLOW", probe(host,"10.10.60.20",port)=="ALLOW")
    for port in (1514,1515):
        listening = docker("hids01","ss","-H","-ltn",f"sport = :{port}").stdout.strip()
        report(f"HIDS-T4: WEB-01 -> HIDS TCP/{port} DROP", bool(listening) and probe("web01","10.10.60.20",port)=="DROP")
    report("HIDS-T5: PC-01 -> SIEM TCP/6514 DROP", probe("pc01","10.10.60.10",6514)=="DROP")
    report("F16: HIDS-01 -> SIEM TCP/6514 ALLOW", probe("hids01","10.10.60.10",6514)=="ALLOW")
    report("F16: SCAN-01 -> SIEM TCP/6514 DROP (ten sam VLAN)", probe("scan01","10.10.60.10",6514)=="DROP")

    # Próbujemy z uprawnionego adresu IP, ale z nieprawidłowym, niebędącym sekretem hasłem.
    # Gdyby manager błędnie zaakceptował enrollment, nie zaliczamy testu.
    before = docker("pc01","sha256sum","/var/ossec/etc/client.keys").stdout
    name = "rejected-" + TOKEN
    r = docker("pc01","/var/ossec/bin/agent-auth","-m","10.10.60.20","-p","1515","-A",name,
               "-v","/var/ossec/etc/bekom-enroll-ca.crt","-P","invalid-"+TOKEN,check=False,timeout=30)
    after = docker("pc01","sha256sum","/var/ossec/etc/client.keys").stdout
    names = docker("hids01","awk","{print $2}","/var/ossec/etc/client.keys").stdout.splitlines()
    report("HIDS-T6: enrollment z błędnym hasłem odrzucony",
           r.returncode != 0 and any(message in (r.stdout+r.stderr).lower()
               for message in ("invalid password", "wrong password", "incorrect password", "password mismatch"))
           and name not in names and before == after)

    # Realtime FIM musi najpierw zakończyć pierwszy skan bazowy.
    for host in HOSTS:
        ok = wait(lambda: docker(host, "grep", "-i", "file integrity monitoring scan ended",
                                 "/var/ossec/logs/ossec.log",check=False).returncode == 0,180)
        if not ok:
            raise RuntimeError(f"{host}: FIM nie zakończył skanu bazowego")
    path = "/etc/bekom-hids-probe/" + TOKEN + ".conf"
    first = TOKEN + "-base\n"
    second = TOKEN + "-changed\n"
    sha1 = hashlib.sha256(first.encode()).hexdigest()
    sha2 = hashlib.sha256(second.encode()).hexdigest()
    proofs = []
    try:
        for host in HOSTS:
            docker(host,"sh","-ec",'printf "%s" "$1" > "$2"',"sh",first,path)
        for host in HOSTS:
            event = wait(lambda: fim(host,path,"added",sha1))
            report(f"HIDS-T2: {host} rzeczywiste utworzenie pliku FIM", bool(event))
            if event: proofs.append(event)
        for host in HOSTS:
            docker(host,"sh","-ec",'printf "%s" "$1" > "$2"',"sh",second,path)
        for host in HOSTS:
            event = wait(lambda: fim(host,path,"modified",sha2))
            report(f"HIDS-T2: {host} rzeczywista zmiana pliku FIM",bool(event))
            if event: proofs.append(event)

        # Nieistniejący użytkownik nie ma hasła ani klucza. Próby tylko przez istniejący bastion.
        failed = 0
        for _ in range(5):
            r = docker("admin01","ssh","-o","BatchMode=yes","-l",TOKEN,"10.10.30.20","true",
                       user="admin",check=False,timeout=20)
            failed += r.returncode != 0 and "Permission denied" in r.stderr
        report("HIDS-T3: pięć rzeczywistych odrzuconych logowań SSH APP-01",failed==5)
        auth = wait(ssh_alert)
        report("HIDS-T3: rzeczywisty alert SSH APP-01 na HIDS",bool(auth))
        if auth: proofs.append(auth)

        spec = importlib.util.spec_from_file_location("siem_test", ROOT/"security/siem/tests/test-services.py")
        siem = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(siem)
        port = 19000 + secrets.randbelow(20000)
        sock = "/tmp/bekom-" + TOKEN + ".sock"
        docker("admin01","ssh","-M","-S",sock,"-f","-N","-o","BatchMode=yes",
               "-o","ExitOnForwardFailure=yes","-L",f"127.0.0.1:{port}:10.10.60.10:443","jump01",user="admin")
        try:
            expected = {str(e["id"]) for e in proofs}
            panel_links = {}
            def from_panel():
                code, body = siem.request(port, "/api/events?q=" + TOKEN)
                if code != "200":
                    raise RuntimeError(f"Panel SIEM HTTP {code}")
                for line in json.loads(body)["hids"]:
                    prefix, sep, payload = line.partition("[source_ip=10.10.60.20]")
                    if not sep or "hids-alert:" not in prefix:
                        continue
                    try:
                        event = json.loads(payload)
                    except ValueError:
                        continue
                    if str(event.get("id")) in expected:
                        panel_links[str(event["id"])] = event
                return len(expected) == 7 and expected == set(panel_links)
            wait(from_panel)
            report("F16/F14: wszystkie 6 dowodów FIM i alert SSH widoczne w panelu po mTLS",
                   len(expected)==7 and expected==set(panel_links))
            (EVIDENCE/"siem-hids.json").write_text(json.dumps(list(panel_links.values()),indent=2,ensure_ascii=False)+"\n")
        finally:
            docker("admin01","ssh","-S",sock,"-O","exit","jump01",user="admin",check=False)
        # Zapisujemy tylko rzeczywiste alerty z tokenem testowym, nigdy klucze.
        (EVIDENCE/"hids-alerts.json").write_text(json.dumps(proofs,indent=2,ensure_ascii=False)+"\n")
    finally:
        for host in HOSTS:
            docker(host,"rm","-f",path,check=False)

if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        report(f"Błąd wykonania: {exc}",False)
    print(f"\nPASSED: {PASSED}\nFAILED: {FAILED}\nTOTAL:  {PASSED+FAILED}")
    sys.exit(1 if FAILED else 0)
