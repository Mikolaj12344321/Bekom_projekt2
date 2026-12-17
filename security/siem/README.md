# SIEM-01 – MVP (BEKOM-11, BEKOM-12)

Odizolowany stos testowy złożony z dwóch kontenerów:
- `siem-collector` (`rsyslog` `8.2302.0`, `TCP/6514` z wymuszonym mTLS `x509/name`, bez odbioru plaintext),
- `bekom-wazuh-manager` (`wazuh/wazuh-manager:4.14.11`, dekoder PCRE2 + reguły `100100–100110`).

## Uruchomienie od zera

```bash
cd security/siem
./up-dev.sh
```

Skrypt tworzy `.env` (z `.env.example`), generuje lokalne CA i certyfikaty w `certs/` (poza Git), uruchamia kontenery, tworzy `/var/log/bekom/firewall.log` (`0644`), idempotentnie dopina `<localfile>` w `ossec.conf` oraz waliduje konfigurację (`wazuh-analysisd -t`).

## Testy i wyszukiwanie zdarzeń

```bash
python3 tests/test-siem.py
docker exec siem-collector grep "BEKOM FW-" /var/log/bekom/firewall.log
docker exec bekom-wazuh-manager grep '"id":"100110"' /var/ossec/logs/alerts/alerts.json
```

*Uwaga:* nie uruchamiaj `tests/test-siem.py` dwukrotnie w oknie `60 s` (zsumuje 4+4 blokady dla `10.10.30.10`).

## Reguły Wazuh (`wazuh/rules/local_rules.xml`)

- `100101` (lvl 3): `ALLOW` (`FW-EDGE` / `FW-INTERNAL`)
- `100102` (lvl 5): `DROP` (pozostałe kierunki)
- `100103` (lvl 7): `DROP GREEN -> RED` (`FW-INTERNAL`, `lan0.30 -> lan0.40`, `10.10.30.0/24 -> 10.10.40.0/24`)
- `100110` (lvl 12, `T1046`): korelacja `>= 5` zdarzeń `100103` z tego samego `srcip` w `60 s`

## Zakres i dalsze kroki (`BEKOM-26`)

- W trybie dev port `6514` jest wystawiony wyłącznie na `127.0.0.1`; podczas integracji `BEKOM-26` mapowanie na host jest usuwane, a `siem01` działa w VLAN 60 (`10.10.60.10`).
- Kontenery `wazuh-indexer` / `wazuh-dashboard` (`HTTPS :443` tylko z `JUMP-01`, `F14`) nie wchodzą w skład tego lekkiego MVP — wyszukiwanie działa w `firewall.log` i `alerts.json`.
- Test wariantu „5 blokad rozłożonych ponad `60 s`” do opcjonalnego uzupełnienia w `BEKOM-26`/`BEKOM-28`.
- Dowody z 17.12.2026: `evidence/bekom-11/` oraz `evidence/bekom-12/`.
