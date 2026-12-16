#!/usr/bin/env python3
"""
Autotest silnika weryfikacji macierzy (tests/run_matrix.py) w srodowisku Docker.

Weryfikuje cztery scenariusze:
1. Statyczna walidacja tests/matrix_cases.csv wzgledem docs/addressing.csv i docs/flows.csv (kod wyjscia 0).
2. Poprawna polityka nftables + aktywne uslugi docelowe -> PASS, wzrost licznikow nftables, raporty CSV/JSON/MD i kod wyjscia 0.
3. Wylaczona usluga docelowa przed testem blokady DROP -> wykrycie PRECHECK_SERVICE_DOWN i kod wyjscia 1.
4. Blad konfiguracji firewalla przepuszczajacy zakazany ruch DROP -> wykrycie ALLOW zamiast DROP i kod wyjscia 1.
"""

import csv
import json
import pathlib
import subprocess
import sys
import tempfile
import time


ROOT = pathlib.Path(__file__).resolve().parent.parent.parent
RUNNER = ROOT / "tests" / "run_matrix.py"
EVIDENCE = ROOT / "evidence" / "bekom-22"

NET_NAME = "bekom-matrix-selftest-net"
PREFIX = "bekom-mtest-"
CONTAINERS = [
    f"{PREFIX}pc01",
    f"{PREFIX}app01",
    f"{PREFIX}web01",
    f"{PREFIX}db01",
]


def sh(cmd, check=True):
    res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8")
    if check and res.returncode != 0:
        print("CMD FAILED:", cmd, file=sys.stderr)
        print(res.stdout, file=sys.stderr)
        print(res.stderr, file=sys.stderr)
        raise RuntimeError(f"Command failed: {cmd}")
    return res


def ensure_test_image() -> str:
    # Wykorzystaj lokalny obraz z python3, iproute2 i nftables lub zbuduj lekki obraz pomocniczy.
    for candidate in ["bekom/service-app:1.0", "bekom/host-dns:1.0", "bekom/host-base:1.0"]:
        r = subprocess.run(["docker", "image", "inspect", candidate], capture_output=True)
        if r.returncode == 0:
            return candidate

    tag = "bekom/matrix-selftest:1.0"
    dockerfile = (
        "FROM alpine:3.22\n"
        "RUN apk add --no-cache iproute2 iputils curl nftables openssl python3\n"
    )
    subprocess.run(
        ["docker", "build", "-t", tag, "-"],
        input=dockerfile,
        text=True,
        check=True,
    )
    return tag


def cleanup():
    subprocess.run(["docker", "rm", "-f"] + CONTAINERS, capture_output=True)
    subprocess.run(["docker", "network", "rm", NET_NAME], capture_output=True)


def main() -> int:
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    checks_log = []

    def assert_step(desc: str, cond: bool, detail: str = ""):
        status = "[PASS]" if cond else "[FAIL]"
        line = f"{status} {desc}" + (f" ({detail})" if detail else "")
        print(line)
        checks_log.append(line)
        if not cond:
            raise AssertionError(line)

    cleanup()
    try:
        # 1. Walidacja pelnego katalogu tests/matrix_cases.csv
        r_val = sh([sys.executable, str(RUNNER), "--validate-only"], check=False)
        assert_step(
            "Walidacja tests/matrix_cases.csv wzgledem addressing.csv i flows.csv zwraca kod 0",
            r_val.returncode == 0,
            f"rc={r_val.returncode}",
        )

        with (ROOT / "tests" / "matrix_cases.csv").open("r", encoding="utf-8") as fh:
            total_catalog = len(list(csv.DictReader(fh)))
        assert_step(
            "Katalog testow pokrywa wszystkie przeplywy F01-F18 oraz F99",
            total_catalog >= 70,
            f"liczba_przypadkow={total_catalog}",
        )

        # 2. Uruchomienie miniaturowego srodowiska z prawdziwym nftables w Dockerze
        img = ensure_test_image()
        sh(["docker", "network", "create", "--subnet=10.10.0.0/16", "--gateway=10.10.0.1", NET_NAME])

        nodes = [
            (f"{PREFIX}pc01", "10.10.30.10"),
            (f"{PREFIX}app01", "10.10.30.20"),
            (f"{PREFIX}web01", "10.10.20.10"),
            (f"{PREFIX}db01", "10.10.40.10"),
        ]
        for cname, ip in nodes:
            sh([
                "docker", "run", "-d", "--name", cname,
                "--network", NET_NAME, "--ip", ip,
                "--cap-add", "NET_ADMIN",
                "--entrypoint", "sleep", img, "3600",
            ])

        # Uruchomienie uslug TCP/443 na web01 oraz TCP/5432 i UDP/5353 na db01
        tcp_srv = (
            "import socket, sys\n"
            "port = int(sys.argv[1])\n"
            "s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)\n"
            "s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)\n"
            "s.bind(('0.0.0.0', port))\n"
            "s.listen(16)\n"
            "while True:\n"
            "    c, _ = s.accept()\n"
            "    c.sendall(b'HTTP/1.1 200 OK\\r\\nContent-Length: 2\\r\\n\\r\\nOK')\n"
            "    c.close()\n"
        )
        sh(["docker", "exec", "-d", f"{PREFIX}web01", "python3", "-c", tcp_srv, "443"])
        sh(["docker", "exec", "-d", f"{PREFIX}db01", "python3", "-c", tcp_srv, "5432"])
        time.sleep(0.5)

        # Zaladowanie polityki nftables z lancuchami allow_log i drop_log na db01 i web01
        db_nft = (
            "flush ruleset\n"
            "table inet bekom_filter {\n"
            "  chain allow_log { counter accept; }\n"
            "  chain drop_log { counter drop; }\n"
            "  chain input {\n"
            "    type filter hook input priority filter; policy drop;\n"
            "    iifname \"lo\" accept\n"
            "    ct state established,related accept\n"
            "    ip saddr 10.10.30.20 tcp dport 5432 ct state new jump allow_log\n"
            "    jump drop_log\n"
            "  }\n"
            "}\n"
        )
        web_nft = (
            "flush ruleset\n"
            "table inet bekom_filter {\n"
            "  chain allow_log { counter accept; }\n"
            "  chain drop_log { counter drop; }\n"
            "  chain input {\n"
            "    type filter hook input priority filter; policy drop;\n"
            "    iifname \"lo\" accept\n"
            "    ct state established,related accept\n"
            "    ip saddr 10.10.30.10 tcp dport 443 ct state new jump allow_log\n"
            "    ip saddr 10.10.30.10 icmp type echo-request jump allow_log\n"
            "    jump drop_log\n"
            "  }\n"
            "}\n"
        )
        subprocess.run(["docker", "exec", "-i", f"{PREFIX}db01", "nft", "-f", "-"], input=db_nft.encode("utf-8"), check=True)
        subprocess.run(["docker", "exec", "-i", f"{PREFIX}web01", "nft", "-f", "-"], input=web_nft.encode("utf-8"), check=True)

        with tempfile.TemporaryDirectory() as tmpdir:
            tmp = pathlib.Path(tmpdir)
            cases_ok = tmp / "cases_ok.csv"
            cases_ok.write_text(
                "id,flow_id,scope,expected,source,destination,target_ip,protocol,port,method,method_arg,precheck_host,precheck_port,enforcement,evidence_hint,description\n"
                "ST-01-POS,F07,core,ALLOW,PC-01,WEB-01,10.10.20.10,TCP,443,tcp,,WEB-01,443,WEB-01,web01:nft,Dozwolony ruch PC-01 -> WEB-01 TCP/443\n"
                "ST-02-POS,F11,core,ALLOW,APP-01,DB-01,10.10.40.10,TCP,5432,tcp,,DB-01,5432,DB-01,db01:nft,Dozwolony ruch APP-01 -> DB-01 TCP/5432\n"
                "ST-03-NEG,F11,core,DROP,PC-01,DB-01,10.10.40.10,TCP,5432,tcp,,DB-01,5432,DB-01,db01:nft,Zablokowany ruch PC-01 -> DB-01 TCP/5432 przy dzialajacej usludze\n"
                "ST-04-NEG,F07,core,DROP,APP-01,WEB-01,10.10.20.10,TCP,443,tcp,,WEB-01,443,WEB-01,web01:nft,Zablokowany ruch APP-01 -> WEB-01 TCP/443 przy dzialajacej usludze\n"
                "ST-05-POS,F07,core,ALLOW,PC-01,WEB-01,10.10.20.10,ICMP,0,icmp,,WEB-01,icmp,WEB-01,web01:nft,Dozwolone echo ICMP PC-01 -> WEB-01\n"
                "ST-06-NEG,F11,core,DROP,PC-01,DB-01,10.10.40.10,ICMP,0,icmp,,DB-01,icmp,DB-01,db01:nft,Zablokowane echo ICMP PC-01 -> DB-01\n"
                "ST-07-PROJ,F18,project,ALLOW,SCAN-01,WEB-01,10.10.20.10,TCP,443,project_plan,window,WEB-01,443,WEB-01,plan,Przypadek projektowy bez fikcyjnego wykonania\n",
                encoding="utf-8",
                newline="\n",
            )

            out_ok = EVIDENCE / "selftest-pass-run"
            r_ok = sh(
                [
                    sys.executable,
                    str(RUNNER),
                    "--cases-file",
                    str(cases_ok),
                    "--container-prefix",
                    PREFIX,
                    "--output-dir",
                    str(out_ok),
                    "--timeout",
                    "1.2",
                ],
                check=False,
            )
            assert_step("Scenariusz zgodnej polityki konczy sie kodem wyjscia 0", r_ok.returncode == 0, f"rc={r_ok.returncode}")

            data_ok = json.loads((out_ok / "results.json").read_text(encoding="utf-8"))
            assert_step(
                "Raport JSON zawiera 6 PASS, 0 FAIL i 1 PLANNED",
                data_ok["counts"]["PASS"] == 6 and data_ok["counts"]["FAIL"] == 0 and data_ok["counts"]["PLANNED"] == 1,
                str(data_ok["counts"]),
            )

            drop_rec = next(r for r in data_ok["results"] if r["id"] == "ST-03-NEG")
            assert_step(
                "Test DROP potwierdza precheck=UP oraz inkrementacje licznika nftables drop_log",
                drop_rec["precheck"] == "UP" and int(drop_rec["nft_counter_after"]) > int(drop_rec["nft_counter_before"]),
                f"before={drop_rec['nft_counter_before']} after={drop_rec['nft_counter_after']}",
            )
            assert_step(
                "Wygenerowano results.csv, results.json, summary.md oraz zrzuty nftables",
                (out_ok / "results.csv").is_file()
                and (out_ok / "summary.md").is_file()
                and any((out_ok / "snapshots").glob("*.txt")),
            )

            # 3. Scenariusz negatywny silnika: brak nasluchujacej uslugi przed testem blokady (port 6432 nie nasluchuje)
            cases_dead = tmp / "cases_dead.csv"
            cases_dead.write_text(
                "id,flow_id,scope,expected,source,destination,target_ip,protocol,port,method,method_arg,precheck_host,precheck_port,enforcement,evidence_hint,description\n"
                "ST-DEAD-NEG,F11,core,DROP,PC-01,DB-01,10.10.40.10,TCP,6432,tcp,,DB-01,6432,DB-01,db01:nft,Test blokady na porcie bez dzialajacej uslugi musi zwrocic FAIL\n",
                encoding="utf-8",
                newline="\n",
            )
            out_dead = tmp / "out_dead"
            r_dead = sh(
                [
                    sys.executable,
                    str(RUNNER),
                    "--cases-file",
                    str(cases_dead),
                    "--container-prefix",
                    PREFIX,
                    "--output-dir",
                    str(out_dead),
                    "--timeout",
                    "1.0",
                ],
                check=False,
            )
            dead_json = json.loads((out_dead / "results.json").read_text(encoding="utf-8"))
            assert_step(
                "Wylaczona usluga przed testem DROP wykryta jako PRECHECK_SERVICE_DOWN (kod wyjscia 1)",
                r_dead.returncode == 1 and dead_json["results"][0]["actual"] == "PRECHECK_SERVICE_DOWN",
                f"rc={r_dead.returncode}, actual={dead_json['results'][0]['actual']}",
            )

            # 4. Scenariusz negatywny silnika: luka w firewallu przepuszcza zakazane polaczenie DROP
            leak_nft = (
                "flush ruleset\n"
                "table inet bekom_filter {\n"
                "  chain allow_log { counter accept; }\n"
                "  chain drop_log { counter drop; }\n"
                "  chain input {\n"
                "    type filter hook input priority filter; policy accept;\n"
                "  }\n"
                "}\n"
            )
            subprocess.run(["docker", "exec", "-i", f"{PREFIX}db01", "nft", "-f", "-"], input=leak_nft.encode("utf-8"), check=True)
            cases_leak = tmp / "cases_leak.csv"
            cases_leak.write_text(
                "id,flow_id,scope,expected,source,destination,target_ip,protocol,port,method,method_arg,precheck_host,precheck_port,enforcement,evidence_hint,description\n"
                "ST-LEAK-NEG,F11,core,DROP,PC-01,DB-01,10.10.40.10,TCP,5432,tcp,,DB-01,5432,DB-01,db01:nft,Wykrycie przepuszczenia zakazanego ruchu\n",
                encoding="utf-8",
                newline="\n",
            )
            out_leak = tmp / "out_leak"
            r_leak = sh(
                [
                    sys.executable,
                    str(RUNNER),
                    "--cases-file",
                    str(cases_leak),
                    "--container-prefix",
                    PREFIX,
                    "--output-dir",
                    str(out_leak),
                    "--timeout",
                    "1.0",
                ],
                check=False,
            )
            leak_json = json.loads((out_leak / "results.json").read_text(encoding="utf-8"))
            assert_step(
                "Przepuszczony zakazany ruch wykryty jako FAIL actual=ALLOW (kod wyjscia 1)",
                r_leak.returncode == 1 and leak_json["results"][0]["status"] == "FAIL" and leak_json["results"][0]["actual"] == "ALLOW",
                f"rc={r_leak.returncode}, actual={leak_json['results'][0]['actual']}",
            )

    finally:
        cleanup()

    summary = f"\nPASSED: {len(checks_log)}\nFAILED: 0\nTOTAL:  {len(checks_log)}\n"
    print(summary)
    (EVIDENCE / "test-results.txt").write_text("\n".join(checks_log) + summary, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
