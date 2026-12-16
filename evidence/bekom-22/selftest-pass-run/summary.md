# Raport automatycznej weryfikacji macierzy komunikacji

- Profil uruchomienia: `auto`
- Zaliczono (`PASS`): **6**
- Niezaliczono (`FAIL`): **0**
- Pominieto (`SKIP` - nieaktywny modul): **0**
- Zakres projektowy (`PLANNED`): **1**

| ID | Wiersz | Źródło | Cel | Protokół/Port | Oczekiwano | Wynik | Precheck | Licznik nft (przed→po) | Status |
|---|---|---|---|---|---|---|---|---|---|
| `ST-01-POS` | `F07` | `PC-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `0→1` | **PASS** |
| `ST-02-POS` | `F11` | `APP-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `ALLOW` | `ALLOW` | `UP` | `0→1` | **PASS** |
| `ST-03-NEG` | `F11` | `PC-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `DROP` | `DROP` | `UP` | `0→2` | **PASS** |
| `ST-04-NEG` | `F07` | `APP-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `0→2` | **PASS** |
| `ST-05-POS` | `F07` | `PC-01` | `WEB-01 (10.10.20.10)` | `ICMP/0` | `ALLOW` | `ALLOW` | `UP` | `1→2` | **PASS** |
| `ST-06-NEG` | `F11` | `PC-01` | `DB-01 (10.10.40.10)` | `ICMP/0` | `DROP` | `DROP` | `UP` | `2→3` | **PASS** |
| `ST-07-PROJ` | `F18` | `SCAN-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `PLANNED_PROJECT` | `N/A` | `—` | **PLANNED** |
