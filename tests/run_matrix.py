#!/usr/bin/env python3
"""
Automatyczna weryfikacja macierzy komunikacji i polityk bezpieczenstwa BEKOM.

Skrypt wykonuje testy pozytywne (ALLOW) oraz negatywne (DROP / odmowa L7)
zdefiniowane w tests/matrix_cases.csv, weryfikuje aktywny nasluch uslugi
docelowej przed kazdym testem blokady, odczytuje liczniki pakietow nftables
i zapisuje raporty CSV, JSON oraz Markdown wraz ze zrzutami regul.
"""

import argparse
import csv
import datetime as dt
import errno
import json
import os
import pathlib
import re
import subprocess
import sys
import time
from typing import Dict, List, Optional, Tuple


ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_CASES = ROOT / "tests" / "matrix_cases.csv"
DEFAULT_ADDRESSING = ROOT / "docs" / "addressing.csv"
DEFAULT_FLOWS = ROOT / "docs" / "flows.csv"
DEFAULT_OUTPUT = ROOT / "evidence" / "matrix"

POC_SCOPES = {"core", "dns", "services", "vpn", "access", "siem"}
ALL_SCOPES = POC_SCOPES | {"project"}
# Split tunnel: only these cases explicitly expect a denial at the routing
# layer (rather than a timeout at the firewall).
ROUTE_DENIAL_CASES = {
    "T-F03-NEG1": ("REMOTE-01", "REMOTE-01", "10.40.10.10", "10.10.20.10", 443, ""),
    "T-F03-NEG2": ("BRANCH-01", "FW-BRANCH", "10.20.10.10", "10.10.40.10", 5432, "lan0"),
    "T-F99-NEG3": ("BRANCH-01", "FW-BRANCH", "10.20.10.10", "10.30.10.10", 8443, "lan0"),
    "T-F99-NEG4": ("REMOTE-01", "REMOTE-01", "10.40.10.10", "10.20.10.10", 8443, ""),
}
PROXY_IP = "10.10.10.20"


def host_to_container(hostname: str, prefix: str = "") -> str:
    name = hostname.strip().lower()
    if not name.startswith("fw-"):
        name = name.replace("-", "")
    return f"{prefix}{name}"


def run_cmd(cmd: List[str], timeout: float = 10.0) -> subprocess.CompletedProcess:
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        # Limit samego procesu Docker/CLI jest niezależny od czasu
        # oczekiwania na odpowiedź pakietu wewnątrz próby.
        timeout=max(60.0, timeout),
    )


def container_running(container: str) -> bool:
    try:
        res = run_cmd(["docker", "inspect", "-f", "{{.State.Running}}", container], timeout=5)
        return res.returncode == 0 and res.stdout.strip() == "true"
    except Exception:
        return False


def container_has_bin(container: str, binary: str) -> bool:
    res = run_cmd(["docker", "exec", container, "sh", "-c", f"command -v {binary}"], timeout=5)
    return res.returncode == 0 and bool(res.stdout.strip())


def validate_catalog(
    cases_path: pathlib.Path,
    addressing_path: pathlib.Path,
    flows_path: pathlib.Path,
) -> Tuple[bool, List[str]]:
    errors: List[str] = []

    if not addressing_path.is_file():
        return False, [f"Brak pliku adresacji: {addressing_path}"]
    if not flows_path.is_file():
        return False, [f"Brak pliku przeplywow: {flows_path}"]
    if not cases_path.is_file():
        return False, [f"Brak katalogu testow: {cases_path}"]

    host_ips: Dict[str, List[str]] = {}
    with addressing_path.open("r", encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            h = row["hostname"].strip()
            ip = row["ip"].strip()
            host_ips.setdefault(h, []).append(ip)

    flow_ids: List[str] = []
    with flows_path.open("r", encoding="utf-8") as fh:
        for row in csv.DictReader(fh):
            flow_ids.append(row["id"].strip())

    seen_test_ids = set()
    flow_coverage: Dict[str, Dict[str, int]] = {
        fid: {"ALLOW": 0, "DROP": 0} for fid in flow_ids
    }

    with cases_path.open("r", encoding="utf-8") as fh:
        cases = list(csv.DictReader(fh))

    if not cases:
        errors.append("Katalog matrix_cases.csv nie zawiera zadnych wierszy.")

    for idx, case in enumerate(cases, start=2):
        tid = case["id"].strip()
        fid = case["flow_id"].strip()
        scope = case["scope"].strip()
        expected = case["expected"].strip()
        src = case["source"].strip()
        dst = case["destination"].strip()
        tip = case["target_ip"].strip()
        proto = case["protocol"].strip()
        pre_host = case["precheck_host"].strip()
        pre_port = case["precheck_port"].strip()
        enf = case["enforcement"].strip()

        if tid in seen_test_ids:
            errors.append(f"Wiersz {idx}: zduplikowany identyfikator testu {tid}")
        seen_test_ids.add(tid)

        if fid not in flow_coverage:
            errors.append(f"Wiersz {idx} ({tid}): nieznany flow_id {fid}")
        if scope not in ALL_SCOPES:
            errors.append(f"Wiersz {idx} ({tid}): nieznany scope {scope}")
        if expected not in {"ALLOW", "DROP"}:
            errors.append(f"Wiersz {idx} ({tid}): nieprawidlowe expected={expected}")
        if proto not in {"TCP", "UDP", "ICMP"}:
            errors.append(f"Wiersz {idx} ({tid}): nieprawidlowy protokol {proto}")

        for label, node in [("source", src), ("destination", dst), ("precheck_host", pre_host), ("enforcement", enf)]:
            if node not in host_ips:
                errors.append(f"Wiersz {idx} ({tid}): nieznany host {label}={node}")

        if dst in host_ips:
            valid_ips = set(host_ips[dst])
            # F02 testuje publiczny DNAT na adresie WAN FW-EDGE (192.0.2.10 -> PROXY-01).
            if fid == "F02" and dst == "PROXY-01":
                valid_ips.update(host_ips.get("FW-EDGE", []))
            if tip not in valid_ips:
                errors.append(
                    f"Wiersz {idx} ({tid}): target_ip={tip} nie pasuje do hosta {dst} ({sorted(valid_ips)})"
                )

        if expected == "DROP" and (not pre_host or not pre_port):
            errors.append(
                f"Wiersz {idx} ({tid}): test DROP wymaga zdefiniowania precheck_host i precheck_port"
            )

        method = case["method"].strip()
        if method == "tcp_no_route" or tid in ROUTE_DENIAL_CASES:
            spec = ROUTE_DENIAL_CASES.get(tid)
            if (not spec or method != "tcp_no_route" or expected != "DROP"
                    or scope != "vpn" or proto != "TCP"
                    or (src, enf, case["method_arg"].strip(), tip, case["port"].strip())
                    != (*spec[:4], str(spec[4]))):
                errors.append(f"Wiersz {idx} ({tid}): nieprawidlowy test izolacji routingu VPN")
        if method == "tcp_fixture" and not (tid == "T-F99-NEG1" and expected == "DROP"
                and proto == "TCP" and src == "PC-01" and dst == pre_host == "WEB-01"
                and tip == "10.10.20.10" and case["port"].strip() == pre_port == "9999"):
            errors.append(f"Wiersz {idx} ({tid}): nieprawidlowy test z tymczasowym nasluchem")

        if fid in flow_coverage and expected in {"ALLOW", "DROP"}:
            flow_coverage[fid][expected] += 1

    for fid, counts in flow_coverage.items():
        if counts["ALLOW"] < 1:
            errors.append(f"Brak testu pozytywnego (ALLOW) dla wiersza macierzy {fid}")
        if counts["DROP"] < 1:
            errors.append(f"Brak testu negatywnego (DROP) dla wiersza macierzy {fid}")

    return len(errors) == 0, errors


def read_nft_ruleset(container: str) -> Optional[str]:
    res = run_cmd(["docker", "exec", container, "nft", "list", "ruleset"], timeout=5)
    if res.returncode == 0:
        return res.stdout

    if os.name != "nt" and hasattr(os, "geteuid") and os.geteuid() == 0:
        pid_res = run_cmd(["docker", "inspect", "-f", "{{.State.Pid}}", container], timeout=5)
        if pid_res.returncode == 0 and pid_res.stdout.strip().isdigit():
            ns_res = run_cmd(
                ["nsenter", "-t", pid_res.stdout.strip(), "-n", "nft", "list", "ruleset"],
                timeout=5,
            )
            if ns_res.returncode == 0:
                return ns_res.stdout
    return None


def extract_nft_counter(ruleset: Optional[str], expected: str) -> Optional[int]:
    if not ruleset:
        return None

    target_chain = "allow_log" if expected == "ALLOW" else "drop_log"
    chain_match = re.search(
        rf"chain\s+{re.escape(target_chain)}\s*\{{(.*?)\}}",
        ruleset,
        flags=re.DOTALL,
    )
    if chain_match:
        packets = [int(x) for x in re.findall(r"counter\s+packets\s+(\d+)", chain_match.group(1))]
        if packets:
            return sum(packets)

    # Dla firewalli hostowych (table inet bekom_host) sumujemy liczniki dopasowan lub odrzucen w input/output.
    if "table inet bekom_host" in ruleset:
        pattern = (
            r"counter\s+packets\s+(\d+)\s+bytes\s+\d+\s+accept"
            if expected == "ALLOW"
            else r"counter\s+packets\s+(\d+)\s+bytes\s+\d+\s+drop"
        )
        packets = [int(x) for x in re.findall(pattern, ruleset)]
        if packets:
            return sum(packets)

    all_packets = [int(x) for x in re.findall(r"counter\s+packets\s+(\d+)", ruleset)]
    return sum(all_packets) if all_packets else None


def check_port_listening(container: str, proto: str, port: str) -> Tuple[bool, str]:
    if port == "icmp":
        res = run_cmd(["docker", "exec", container, "ip", "-4", "-br", "addr"], timeout=5)
        ok = res.returncode == 0 and bool(res.stdout.strip())
        return ok, "icmp_stack_up" if ok else "interface_down"

    flag = "-uln" if proto == "UDP" else "-tln"
    res = run_cmd(["docker", "exec", container, "ss", "-H", flag], timeout=5)
    if res.returncode != 0:
        return False, f"ss_error:{res.stderr.strip()}"

    pattern = re.compile(rf"(?:0\.0\.0\.0|\*|\[::\]|\d+\.\d+\.\d+\.\d+):{re.escape(str(port))}\b")
    for line in res.stdout.splitlines():
        if pattern.search(line):
            return True, "listening"
    return False, f"port_{proto.lower()}_{port}_not_listening"


def exec_python_in_netns(container: str, py_code: str, timeout: float) -> subprocess.CompletedProcess:
    if container_has_bin(container, "python3"):
        return run_cmd(["docker", "exec", container, "python3", "-c", py_code], timeout=timeout)

    if os.name != "nt" and hasattr(os, "geteuid") and os.geteuid() == 0:
        pid_res = run_cmd(["docker", "inspect", "-f", "{{.State.Pid}}", container], timeout=5)
        if pid_res.returncode == 0 and pid_res.stdout.strip().isdigit():
            return run_cmd(
                ["nsenter", "-t", pid_res.stdout.strip(), "-n", sys.executable, "-c", py_code],
                timeout=timeout,
            )

    return subprocess.CompletedProcess(args=[], returncode=127, stdout="", stderr="no_python_in_netns")


def start_ephemeral_listener(container: str, proto: str, port: int) -> Optional[str]:
    pid_file = f"/tmp/bekom_ephemeral_{proto.lower()}_{port}.pid"
    if container_has_bin(container, "python3"):
        py_code = (
            "import os, socket\n"
            f"proto, port, pidf = {proto!r}, {int(port)}, {pid_file!r}\n"
            "s = socket.socket(socket.AF_INET, socket.SOCK_STREAM if proto == 'TCP' else socket.SOCK_DGRAM)\n"
            "s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\n"
            "s.bind(('0.0.0.0', port))\n"
            "if proto == 'TCP': s.listen(16)\n"
            "open(pidf, 'w').write(str(os.getpid()))\n"
            "while True:\n"
            "    if proto == 'TCP':\n"
            "        conn, _ = s.accept()\n"
            "        try:\n"
            "            conn.recv(64)\n"
            "            conn.sendall(b'BEKOM-OK')\n"
            "        except Exception:\n"
            "            pass\n"
            "        finally:\n"
            "            conn.close()\n"
            "    else:\n"
            "        data, addr = s.recvfrom(512)\n"
            "        s.sendto(b'BEKOM-OK', addr)\n"
        )
        run_cmd(["docker", "exec", "-d", container, "python3", "-c", py_code], timeout=5)
    elif container_has_bin(container, "nc"):
        nc_flag = "-u" if proto == "UDP" else "-k"
        run_cmd(
            [
                "docker",
                "exec",
                "-d",
                container,
                "sh",
                "-c",
                f"nc -l {nc_flag} -p {int(port)} >/dev/null 2>&1 & echo $! > '{pid_file}'",
            ],
            timeout=5,
        )
    else:
        return None

    for _ in range(10):
        ok, _ = check_port_listening(container, proto, str(port))
        if ok:
            return pid_file
        time.sleep(0.1)
    return None


def stop_ephemeral_listener(container: str, pid_file: Optional[str]) -> None:
    if not pid_file:
        return
    run_cmd(
        [
            "docker",
            "exec",
            container,
            "sh",
            "-c",
            f"[ -f '{pid_file}' ] && kill $(cat '{pid_file}') 2>/dev/null || true; rm -f '{pid_file}'",
        ],
        timeout=5,
    )


def build_dns_query_hex(qname: str) -> str:
    header = bytes.fromhex("be0101000001000000000000")
    labels = b"".join(
        bytes([len(part)]) + part.encode("ascii")
        for part in qname.strip(".").split(".")
        if part
    ) + b"\x00"
    question = labels + bytes.fromhex("00010001")
    return (header + question).hex()


def probe_socket(
    src_container: str,
    proto: str,
    target_ip: str,
    port: int,
    bind_ip: str = "",
    dns_qname: str = "",
    timeout_s: float = 1.8,
) -> Tuple[str, str]:
    payload_hex = (
        build_dns_query_hex(dns_qname)
        if dns_qname
        else b"BEKOM-MATRIX-PROBE".hex()
    )
    py = (
        "import socket, sys\n"
        f"proto, host, port = {proto!r}, {target_ip!r}, {int(port)}\n"
        f"bind_ip, timeout_s = {bind_ip!r}, {float(timeout_s)}\n"
        f"payload = bytes.fromhex({payload_hex!r})\n"
        "stype = socket.SOCK_STREAM if proto == 'TCP' else socket.SOCK_DGRAM\n"
        "s = socket.socket(socket.AF_INET, stype)\n"
        "s.settimeout(timeout_s)\n"
        "try:\n"
        "    if bind_ip:\n"
        "        s.bind((bind_ip, 0))\n"
        "    s.connect((host, port))\n"
        "    if proto == 'UDP':\n"
        "        s.sendall(payload)\n"
        "        data = s.recv(512)\n"
        "        print('ALLOW:udp_bytes=' + str(len(data)))\n"
        "        sys.exit(0)\n"
        "    print('ALLOW:tcp_connected')\n"
        "    sys.exit(0)\n"
        "except socket.timeout:\n"
        "    print('TIMEOUT')\n"
        "    sys.exit(1)\n"
        "except ConnectionRefusedError:\n"
        "    print('REFUSED')\n"
        "    sys.exit(2)\n"
        "except OSError as e:\n"
        "    print(f'OSERROR:errno={e.errno}:{e}')\n"
        "    sys.exit(3)\n"
        "finally:\n"
        "    s.close()\n"
    )
    res = exec_python_in_netns(src_container, py, timeout=timeout_s + 4)
    if res.returncode == 127 and container_has_bin(src_container, "nc"):
        nc_cmd = ["docker", "exec", src_container, "nc", "-z", "-w", str(max(1, int(round(timeout_s))))]
        if proto == "UDP":
            nc_cmd.append("-u")
        if bind_ip:
            nc_cmd.extend(["-s", bind_ip])
        nc_cmd.extend([target_ip, str(port)])
        nc_res = run_cmd(nc_cmd, timeout=timeout_s + 4)
        if nc_res.returncode == 0:
            return "ALLOW", "ALLOW:nc_connected"
        return "DROP", "TIMEOUT_OR_BLOCKED"

    out = (res.stdout.strip() or res.stderr.strip()).splitlines()[0] if (res.stdout.strip() or res.stderr.strip()) else f"rc={res.returncode}"
    if res.returncode == 0:
        return "ALLOW", out
    if res.returncode == 1 or "TIMEOUT" in out:
        return "DROP", "TIMEOUT"
    if res.returncode == 2 or "REFUSED" in out:
        return "REFUSED", out
    return "OSERROR", out


def probe_route_denial(tid: str, src_container: str, route_container: str,
                       src_ip: str, target_ip: str, port: int,
                       timeout_s: float) -> Tuple[str, str]:
    spec = ROUTE_DENIAL_CASES.get(tid)
    if not spec or (src_ip, target_ip, port) != spec[2:5]:
        return "ERROR", "niezatwierdzony scenariusz tcp_no_route"
    ingress = spec[5]

    def route_lookup(ip: str):
        cmd = ["docker", "exec", "-e", "LC_ALL=C", route_container,
               "ip", "-4", "route", "get", ip, "from", src_ip]
        if ingress:
            cmd += ["iif", ingress]
        res = run_cmd(cmd, timeout=5)
        return res.returncode, " ".join((res.stdout + " " + res.stderr).split())

    good_rc, good_route = route_lookup(PROXY_IP)
    bad_rc, bad_route = route_lookup(target_ip)
    proof = (f"node={route_container}; source={src_ip}; ingress={ingress or 'local'}; "
             f"proxy_route_rc={good_rc}: {good_route}; "
             f"denied_route_rc={bad_rc}: {bad_route}")
    if good_rc != 0 or not re.search(r"\bdev wg0\b", good_route):
        return "ROUTE_CONTROL_FAILED", proof
    # Do not equate any failed ip command (or any OSError) with a deny.
    if bad_rc == 0 or not re.search(r"\bNetwork (?:is )?unreachable\b", bad_route):
        return "ROUTE_NOT_DENIED", proof
    ctl, ctl_detail = probe_socket(src_container, "TCP", PROXY_IP, 443,
                                   bind_ip=src_ip, timeout_s=timeout_s)
    actual, detail = probe_socket(src_container, "TCP", target_ip, port,
                                  bind_ip=src_ip, timeout_s=timeout_s)
    proof += f"; proxy_tcp={ctl}:{ctl_detail}; denied_tcp={actual}:{detail}"
    if ctl != "ALLOW":
        return "ROUTE_CONTROL_FAILED", proof
    if actual == "OSERROR" and detail.startswith(f"OSERROR:errno={errno.ENETUNREACH}:"):
        return "NO_ROUTE", proof
    return "ROUTE_PROBE_MISMATCH", proof


def execute_case(
    case: Dict[str, str],
    prefix: str,
    ephemeral_listeners: bool,
    timeout_s: float,
) -> Dict[str, object]:
    now_iso = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    tid = case["id"].strip()
    fid = case["flow_id"].strip()
    scope = case["scope"].strip()
    expected = case["expected"].strip()
    src_host = case["source"].strip()
    dst_host = case["destination"].strip()
    target_ip = case["target_ip"].strip()
    proto = case["protocol"].strip()
    port = int(case["port"].strip())
    method = case["method"].strip()
    method_arg = case["method_arg"].strip()
    pre_host = case["precheck_host"].strip()
    pre_port = case["precheck_port"].strip()
    enf_host = case["enforcement"].strip()

    src_c = host_to_container(src_host, prefix)
    pre_c = host_to_container(pre_host, prefix)
    enf_c = host_to_container(enf_host, prefix)

    base_record = {
        "id": tid,
        "flow_id": fid,
        "scope": scope,
        "source": src_host,
        "destination": f"{dst_host} ({target_ip})",
        "protocol": proto,
        "port": port,
        "expected": expected,
        "actual": "",
        "status": "",
        "precheck": "N/A",
        "timestamp": now_iso,
        "enforcement": enf_host,
        "nft_counter_before": "",
        "nft_counter_after": "",
        "evidence_path": "",
        "details": "",
    }

    if scope == "project" or method == "project_plan":
        base_record["actual"] = "PLANNED_PROJECT"
        base_record["status"] = "PLANNED"
        base_record["details"] = "Scenariusz dla uslugi projektowanej (bez fikcyjnego wyniku PoC)"
        return base_record

    for label, cont in [("source", src_c), ("precheck", pre_c), ("enforcement", enf_c)]:
        if not container_running(cont):
            base_record["actual"] = f"MISSING_CONTAINER:{cont}"
            base_record["status"] = "SKIP"
            base_record["details"] = f"Kontener {cont} ({label}) nie jest uruchomiony"
            return base_record

    if method == "tcp_no_route":
        # Never use nftables counters as proof for a packet that cannot be routed.
        spec = ROUTE_DENIAL_CASES.get(tid)
        if (not spec or expected != "DROP" or proto != "TCP" or scope != "vpn"
                or (src_host, enf_host, method_arg, target_ip, port) != spec[:5]):
            base_record.update(actual="ERROR", status="FAIL", details="nieprawidlowy scenariusz tcp_no_route")
            return base_record
        listening, pre_detail = check_port_listening(pre_c, proto, pre_port)
        base_record["precheck"] = "UP" if listening else f"DOWN ({pre_detail})"
        if not listening:
            base_record.update(actual="PRECHECK_SERVICE_DOWN", status="FAIL", details=pre_detail)
        else:
            actual, details = probe_route_denial(tid, src_c, enf_c, method_arg,
                                                 target_ip, port, timeout_s)
            base_record.update(actual=actual, status="PASS" if actual == "NO_ROUTE" else "FAIL", details=details)
        base_record["route_proof"] = True
        return base_record

    fixture = method == "tcp_fixture"
    if fixture and not (tid == "T-F99-NEG1" and expected == "DROP" and proto == "TCP"
            and src_host == "PC-01" and dst_host == pre_host == "WEB-01"
            and target_ip == "10.10.20.10" and port == 9999 and pre_port == "9999"):
        base_record.update(actual="ERROR", status="FAIL", details="niezatwierdzony nasluch testowy")
        return base_record
    ephemeral_pid: Optional[str] = None
    try:
        # Kontrola wstepna dostepnosci uslugi docelowej (obowiazkowa przed kazdym testem DROP).
        listening, pre_detail = check_port_listening(pre_c, proto, pre_port)
        if not listening and (
                (fixture and pre_detail == "port_tcp_9999_not_listening")
                or (ephemeral_listeners and pre_port != "icmp" and method in {"tcp", "udp", "udp_dns"})):
            ephemeral_pid = start_ephemeral_listener(pre_c, proto, int(pre_port))
            listening, pre_detail = check_port_listening(pre_c, proto, pre_port)
            if listening:
                pre_detail = "ephemeral_listener_up"

        base_record["precheck"] = "UP" if listening else f"DOWN ({pre_detail})"

        if expected == "DROP" and not listening:
            base_record["actual"] = "PRECHECK_SERVICE_DOWN"
            base_record["status"] = "FAIL"
            base_record["details"] = (
                f"Brak nasluchujacej uslugi na {pre_c}:{pre_port} ({proto}) przed testem blokady"
            )
            return base_record

        nft_before = extract_nft_counter(read_nft_ruleset(enf_c), expected)
        base_record["nft_counter_before"] = "" if nft_before is None else nft_before

        actual = "ERROR"
        detail = ""

        if method in {"tcp", "tcp_fixture"}:
            actual, detail = probe_socket(src_c, "TCP", target_ip, port, bind_ip=method_arg, timeout_s=timeout_s)
        elif method == "udp":
            actual, detail = probe_socket(src_c, "UDP", target_ip, port, bind_ip=method_arg, timeout_s=timeout_s)
        elif method == "udp_dns":
            qname = method_arg or "web01.bekom.test"
            actual, detail = probe_socket(src_c, "UDP", target_ip, port, dns_qname=qname, timeout_s=timeout_s)
        elif method == "icmp":
            res = run_cmd(["docker", "exec", src_c, "ping", "-c", "1", "-W", "1", target_ip], timeout=5)
            if res.returncode == 0:
                actual, detail = "ALLOW", "icmp_echo_reply"
            else:
                actual, detail = "DROP", "icmp_no_reply"
        elif method == "wg_handshake":
            iface = method_arg or "wg0"
            res = run_cmd(["docker", "exec", src_c, "wg", "show", iface, "latest-handshakes"], timeout=5)
            if res.returncode != 0:
                actual, detail = "MISSING_FEATURE", "brak interfejsu WireGuard"
            else:
                stamps = [int(parts[1]) for line in res.stdout.splitlines() for parts in [line.split()] if len(parts) >= 2 and parts[1].isdigit()]
                if any(ts > 0 for ts in stamps):
                    actual, detail = "ALLOW", f"wg_handshake_active:{max(stamps)}"
                else:
                    actual, detail = "DROP", "wg_no_handshake"
        elif method == "dig_resolve":
            qname, exp_ip = method_arg.split("=", 1)
            if not container_has_bin(src_c, "dig"):
                actual, detail = "MISSING_FEATURE", f"{src_c}: brak narzedzia dig"
            else:
                res = run_cmd(
                    ["docker", "exec", src_c, "dig", "+short", "+time=2", "+tries=1", f"@{target_ip}", qname, "A"],
                    timeout=6,
                )
                ans = res.stdout.strip().splitlines()[-1].strip() if res.stdout.strip() else ""
                if res.returncode == 0 and ans == exp_ip:
                    actual, detail = "ALLOW", f"{qname}={ans}"
                else:
                    actual, detail = "DROP", f"dig_ans={ans or 'empty'}"
        elif method in {"https_status", "https_deny_status"}:
            parts = method_arg.split(":")
            want_code = parts[0]
            url_path = parts[1] if len(parts) > 1 else "/"
            iface_ip = parts[2] if len(parts) > 2 else ""
            cmd = ["docker", "exec", src_c, "curl", "-k", "-s", "-o", "/dev/null", "-w", "%{http_code}", "--connect-timeout", "3"]
            if iface_ip:
                cmd.extend(["--interface", iface_ip])
            cmd.append(f"https://{target_ip}:{port}{url_path}")
            res = run_cmd(cmd, timeout=7)
            got_code = res.stdout.strip()
            if method == "https_status":
                actual = "ALLOW" if got_code == want_code else "ERROR"
            else:
                actual = "DROP" if got_code == want_code else ("ALLOW" if got_code == "200" else "ERROR")
            detail = f"http_code={got_code} (expected={want_code})"
        elif method == "https_json_key":
            want_key, url_path = method_arg.split(":", 1)
            res = run_cmd(
                ["docker", "exec", src_c, "curl", "-k", "-fsS", "--connect-timeout", "3", f"https://{target_ip}:{port}{url_path}"],
                timeout=7,
            )
            if res.returncode == 0:
                try:
                    data = json.loads(res.stdout)
                    actual = "ALLOW" if want_key in data else "ERROR"
                    detail = f"json_keys={sorted(data.keys())}"
                except Exception:
                    actual, detail = "ERROR", "not_json_service"
            else:
                actual, detail = "DROP", res.stderr.strip()[:80]
        elif method == "smb_anon_deny":
            if not container_has_bin(src_c, "smbclient"):
                actual, detail = "MISSING_FEATURE", f"{src_c}: brak smbclient"
            else:
                res = run_cmd(
                    ["docker", "exec", src_c, "smbclient", "-N", "--option=client min protocol=SMB3", f"//{target_ip}/{method_arg}", "-c", "ls"],
                    timeout=7,
                )
                actual = "DROP" if res.returncode != 0 else "ALLOW"
                detail = "smb_anonymous_rejected" if res.returncode != 0 else "smb_anonymous_allowed"
        else:
            actual, detail = "ERROR", f"nieznana metoda {method}"

        nft_after = extract_nft_counter(read_nft_ruleset(enf_c), expected)
        base_record["nft_counter_after"] = "" if nft_after is None else nft_after
        base_record["actual"] = actual
        base_record["details"] = detail + ("; listener=ephemeral" if ephemeral_pid else ("; listener=existing" if fixture else ""))

        if actual == "MISSING_FEATURE":
            base_record["status"] = "SKIP"
        elif expected == "ALLOW" and actual == "ALLOW":
            base_record["status"] = "PASS"
        elif expected == "DROP" and actual == "DROP":
            base_record["status"] = "PASS"
        else:
            base_record["status"] = "FAIL"

        return base_record
    finally:
        stop_ephemeral_listener(pre_c, ephemeral_pid)


def write_reports(
    output_dir: pathlib.Path,
    records: List[Dict[str, object]],
    profile: str,
    prefix: str,
) -> Dict[str, int]:
    output_dir.mkdir(parents=True, exist_ok=True)
    snap_dir = output_dir / "snapshots"
    snap_dir.mkdir(parents=True, exist_ok=True)

    # Zrzut regul i licznikow z aktywnych punktow egzekucji.
    enforcers = sorted({str(r["enforcement"]) for r in records if r["status"] in {"PASS", "FAIL"}})
    snap_map: Dict[str, str] = {}
    for enf in enforcers:
        cont = host_to_container(enf, prefix)
        if container_running(cont):
            ruleset = read_nft_ruleset(cont)
            if ruleset:
                rel_path = f"snapshots/{cont}-ruleset.txt"
                (output_dir / rel_path).write_text(ruleset.strip() + "\n", encoding="utf-8", newline="\n")
                snap_map[enf] = (output_dir / rel_path).relative_to(output_dir).as_posix()

    for rec in records:
        enf = str(rec["enforcement"])
        if rec["status"] == "PLANNED":
            rec["evidence_path"] = "docs/verification.md"
        elif rec.get("route_proof"):
            rel_path = f"snapshots/{rec['id']}-route.txt"
            (output_dir / rel_path).write_text(
                f"{rec['timestamp']} {rec['status']} {rec['actual']} precheck={rec['precheck']}\n"
                f"{rec['details']}\n", encoding="utf-8")
            rec["evidence_path"] = rel_path
        elif enf in snap_map:
            rec["evidence_path"] = snap_map[enf]

    csv_fields = [
        "id",
        "flow_id",
        "scope",
        "source",
        "destination",
        "protocol",
        "port",
        "expected",
        "actual",
        "status",
        "precheck",
        "timestamp",
        "enforcement",
        "nft_counter_before",
        "nft_counter_after",
        "evidence_path",
        "details",
    ]
    with (output_dir / "results.csv").open("w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=csv_fields, lineterminator="\n")
        writer.writeheader()
        for rec in records:
            writer.writerow({k: rec.get(k, "") for k in csv_fields})

    counts = {
        "PASS": sum(1 for r in records if r["status"] == "PASS"),
        "FAIL": sum(1 for r in records if r["status"] == "FAIL"),
        "SKIP": sum(1 for r in records if r["status"] == "SKIP"),
        "PLANNED": sum(1 for r in records if r["status"] == "PLANNED"),
        "TOTAL": len(records),
    }

    summary_payload = {
        "generated_at_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "profile": profile,
        "counts": counts,
        "results": records,
    }
    (output_dir / "results.json").write_text(
        json.dumps(summary_payload, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
        newline="\n",
    )

    md_lines = [
        "# Raport automatycznej weryfikacji macierzy komunikacji",
        "",
        f"- Profil uruchomienia: `{profile}`",
        f"- Zaliczono (`PASS`): **{counts['PASS']}**",
        f"- Niezaliczono (`FAIL`): **{counts['FAIL']}**",
        f"- Pominieto (`SKIP` - nieaktywny modul): **{counts['SKIP']}**",
        f"- Zakres projektowy (`PLANNED`): **{counts['PLANNED']}**",
        "",
        "| ID | Wiersz | Źródło | Cel | Protokół/Port | Oczekiwano | Wynik | Precheck | Licznik nft (przed→po) | Status |",
        "|---|---|---|---|---|---|---|---|---|---|",
    ]
    for r in records:
        cnt = (
            f"{r['nft_counter_before']}→{r['nft_counter_after']}"
            if r["nft_counter_before"] != "" or r["nft_counter_after"] != ""
            else "—"
        )
        md_lines.append(
            f"| `{r['id']}` | `{r['flow_id']}` | `{r['source']}` | `{r['destination']}` | "
            f"`{r['protocol']}/{r['port']}` | `{r['expected']}` | `{r['actual']}` | "
            f"`{r['precheck']}` | `{cnt}` | **{r['status']}** |"
        )
    (output_dir / "summary.md").write_text("\n".join(md_lines) + "\n", encoding="utf-8", newline="\n")
    return counts


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Automatyczne testy weryfikacyjne macierzy komunikacji BEKOM."
    )
    parser.add_argument(
        "--profile",
        choices=["auto", "core", "full"],
        default="auto",
        help="auto: wykonuje testy aktywnych modulow; core: tylko bazowa siec lokalna; full: wymaga wszystkich modulow PoC",
    )
    parser.add_argument("--cases-file", type=pathlib.Path, default=DEFAULT_CASES)
    parser.add_argument("--addressing-file", type=pathlib.Path, default=DEFAULT_ADDRESSING)
    parser.add_argument("--flows-file", type=pathlib.Path, default=DEFAULT_FLOWS)
    parser.add_argument("--output-dir", type=pathlib.Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--container-prefix", default="")
    parser.add_argument(
        "--ephemeral-listeners",
        action="store_true",
        help="Tymczasowo uruchamia odbiorniki na kontenerach szkieletowych bez wdrozonej uslugi docelowej",
    )
    parser.add_argument("--timeout", type=float, default=1.8)
    parser.add_argument(
        "--validate-only",
        action="store_true",
        help="Wylacznie statyczna kontrola spojnosci matrix_cases.csv z addressing.csv i flows.csv",
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()

    if args.cases_file == DEFAULT_CASES:
        ok, errors = validate_catalog(args.cases_file, args.addressing_file, args.flows_file)
        if not ok:
            print("[ERROR] Blad spojnosci katalogu testow:", file=sys.stderr)
            for err in errors:
                print(f"  - {err}", file=sys.stderr)
            return 2
        print("[OK] Walidacja katalogu testow wzgledem addressing.csv i flows.csv zakonczona powodzeniem.")
        if args.validate_only:
            return 0
    elif args.validate_only:
        if not args.cases_file.is_file():
            print(f"[ERROR] Brak pliku {args.cases_file}", file=sys.stderr)
            return 2
        print(f"[OK] Plik testow {args.cases_file} istnieje.")
        return 0

    with args.cases_file.open("r", encoding="utf-8") as fh:
        all_cases = list(csv.DictReader(fh))

    selected: List[Dict[str, str]] = []
    for case in all_cases:
        sc = case["scope"].strip()
        if args.profile == "core" and sc not in {"core", "project"}:
            continue
        selected.append(case)

    records: List[Dict[str, object]] = []
    for case in selected:
        rec = execute_case(
            case,
            prefix=args.container_prefix,
            ephemeral_listeners=args.ephemeral_listeners,
            timeout_s=args.timeout,
        )
        if args.profile == "full" and rec["status"] == "SKIP":
            rec["status"] = "FAIL"
            rec["details"] = f"[TRYB FULL] Brak wymaganego modulu PoC: {rec['details']}"
        print(
            f"[{rec['status']}] {rec['id']} ({rec['flow_id']}): "
            f"{rec['source']} -> {rec['destination']} {rec['protocol']}/{rec['port']} "
            f"expected={rec['expected']} actual={rec['actual']} precheck={rec['precheck']}",
            flush=True,
        )
        records.append(rec)

    counts = write_reports(args.output_dir, records, args.profile, args.container_prefix)

    print("\n========================================")
    print("PODSUMOWANIE WERYFIKACJI MACIERZY")
    print(f"PASS:    {counts['PASS']}")
    print(f"FAIL:    {counts['FAIL']}")
    print(f"SKIP:    {counts['SKIP']}")
    print(f"PLANNED: {counts['PLANNED']}")
    print(f"RAPORT:  {args.output_dir / 'results.csv'}")
    print("========================================")

    if counts["FAIL"] > 0:
        return 1
    if counts["PASS"] == 0:
        print("[ERROR] Nie wykonano zadnego aktywnego testu (uruchom srodowisko przed testami).", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
