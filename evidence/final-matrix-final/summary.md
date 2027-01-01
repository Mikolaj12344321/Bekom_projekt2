# Raport automatycznej weryfikacji macierzy komunikacji

- Profil uruchomienia: `full`
- Zaliczono (`PASS`): **85**
- Niezaliczono (`FAIL`): **0**
- Pominieto (`SKIP` - nieaktywny modul): **0**
- Zakres projektowy (`PLANNED`): **1**

| ID | Wiersz | Źródło | Cel | Protokół/Port | Oczekiwano | Wynik | Precheck | Licznik nft (przed→po) | Status |
|---|---|---|---|---|---|---|---|---|---|
| `T-F01a-POS` | `F01` | `FW-BRANCH` | `FW-EDGE (192.0.2.10)` | `UDP/51820` | `ALLOW` | `ALLOW` | `UP` | `32→32` | **PASS** |
| `T-F01b-POS` | `F01` | `FW-CLOUD` | `FW-EDGE (192.0.2.10)` | `UDP/51821` | `ALLOW` | `ALLOW` | `UP` | `32→32` | **PASS** |
| `T-F01c-POS` | `F01` | `REMOTE-01` | `FW-EDGE (192.0.2.10)` | `UDP/51822` | `ALLOW` | `ALLOW` | `UP` | `32→32` | **PASS** |
| `T-F01-NEG1` | `F01` | `REMOTE-01` | `FW-EDGE (192.0.2.10)` | `UDP/51820` | `DROP` | `DROP` | `UP` | `6→7` | **PASS** |
| `T-F01-NEG2` | `F01` | `REMOTE-01` | `FW-EDGE (192.0.2.10)` | `TCP/22` | `DROP` | `DROP` | `UP` | `7→9` | **PASS** |
| `T-F02-POS` | `F02` | `REMOTE-01` | `PROXY-01 (192.0.2.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `32→33` | **PASS** |
| `T-F02-L7-POS` | `F02` | `REMOTE-01` | `PROXY-01 (192.0.2.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `333→365` | **PASS** |
| `T-F02-NEG1` | `F02` | `REMOTE-01` | `PROXY-01 (10.10.10.20)` | `TCP/443` | `DROP` | `DROP` | `UP` | `9→9` | **PASS** |
| `T-F02-L7-NEG` | `F02` | `REMOTE-01` | `PROXY-01 (192.0.2.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `6→6` | **PASS** |
| `T-F03a-POS` | `F03` | `BRANCH-01` | `PROXY-01 (10.10.10.20)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `35→36` | **PASS** |
| `T-F03b-POS` | `F03` | `CLOUD-01` | `PROXY-01 (10.10.10.20)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `36→37` | **PASS** |
| `T-F03c-POS` | `F03` | `REMOTE-01` | `PROXY-01 (10.10.10.20)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `37→38` | **PASS** |
| `T-F03-NEG1` | `F03` | `REMOTE-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `DROP` | `NO_ROUTE` | `UP` | `—` | **PASS** |
| `T-F03-NEG2` | `F03` | `BRANCH-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `DROP` | `NO_ROUTE` | `UP` | `—` | **PASS** |
| `T-F03-L7-NEG` | `F03` | `REMOTE-01` | `PROXY-01 (10.10.10.20)` | `TCP/443` | `DROP` | `DROP` | `UP` | `6→6` | **PASS** |
| `T-F04a-POS` | `F04` | `PROXY-01` | `BRANCH-01 (10.20.10.10)` | `TCP/8443` | `ALLOW` | `ALLOW` | `UP` | `41→42` | **PASS** |
| `T-F04b-POS` | `F04` | `PROXY-01` | `CLOUD-01 (10.30.10.10)` | `TCP/8443` | `ALLOW` | `ALLOW` | `UP` | `42→43` | **PASS** |
| `T-F04c-POS` | `F04` | `PROXY-01` | `REMOTE-01 (10.40.10.10)` | `TCP/8443` | `ALLOW` | `ALLOW` | `UP` | `43→44` | **PASS** |
| `T-F04-NEG` | `F04` | `DNS-01` | `REMOTE-01 (10.40.10.10)` | `TCP/8443` | `DROP` | `DROP` | `UP` | `9→9` | **PASS** |
| `T-F05-POS` | `F05` | `PROXY-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `107→108` | **PASS** |
| `T-F05-NEG1` | `F05` | `PROXY-01` | `APP-01 (10.10.30.20)` | `TCP/8443` | `DROP` | `DROP` | `UP` | `46→46` | **PASS** |
| `T-F05-NEG2` | `F05` | `DNS-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `46→46` | **PASS** |
| `T-F06-POS` | `F06` | `WEB-01` | `APP-01 (10.10.30.20)` | `TCP/8443` | `ALLOW` | `ALLOW` | `UP` | `108→109` | **PASS** |
| `T-F06-NEG1` | `F06` | `WEB-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `DROP` | `DROP` | `UP` | `46→46` | **PASS** |
| `T-F06-NEG2` | `F06` | `SHARED-01` | `APP-01 (10.10.30.20)` | `TCP/8443` | `DROP` | `DROP` | `UP` | `46→46` | **PASS** |
| `T-F07a-POS` | `F07` | `PC-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `109→110` | **PASS** |
| `T-F07b-POS` | `F07` | `PC-02` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `110→111` | **PASS** |
| `T-F07-L7-POS` | `F07` | `PC-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `297→330` | **PASS** |
| `T-F07-NEG1` | `F07` | `PC-01` | `WEB-01 (10.10.20.10)` | `TCP/22` | `DROP` | `DROP` | `UP` | `46→48` | **PASS** |
| `T-F07-NEG2` | `F07` | `APP-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `48→48` | **PASS** |
| `T-F08a-POS` | `F08` | `PC-01` | `SHARED-01 (10.10.20.20)` | `TCP/445` | `ALLOW` | `ALLOW` | `UP` | `114→115` | **PASS** |
| `T-F08b-POS` | `F08` | `PC-02` | `SHARED-01 (10.10.20.20)` | `TCP/445` | `ALLOW` | `ALLOW` | `UP` | `115→116` | **PASS** |
| `T-F08-L7-NEG` | `F08` | `PC-01` | `SHARED-01 (10.10.20.20)` | `TCP/445` | `DROP` | `DROP` | `UP` | `8→8` | **PASS** |
| `T-F08-NEG1` | `F08` | `PC-01` | `SHARED-01 (10.10.20.20)` | `TCP/22` | `DROP` | `DROP` | `UP` | `48→50` | **PASS** |
| `T-F08-NEG2` | `F08` | `APP-01` | `SHARED-01 (10.10.20.20)` | `TCP/445` | `DROP` | `DROP` | `UP` | `50→50` | **PASS** |
| `T-F09a-POS` | `F09` | `PC-01` | `DNS-02 (10.10.20.53)` | `UDP/53` | `ALLOW` | `ALLOW` | `UP` | `118→120` | **PASS** |
| `T-F09b-POS` | `F09` | `PC-02` | `DNS-02 (10.10.20.53)` | `TCP/53` | `ALLOW` | `ALLOW` | `UP` | `120→121` | **PASS** |
| `T-F09c-POS` | `F09` | `APP-01` | `DNS-02 (10.10.20.53)` | `TCP/53` | `ALLOW` | `ALLOW` | `UP` | `121→122` | **PASS** |
| `T-F09-DNS-POS` | `F09` | `PC-01` | `DNS-02 (10.10.20.53)` | `UDP/53` | `ALLOW` | `ALLOW` | `UP` | `226→228` | **PASS** |
| `T-F09-NEG` | `F09` | `PC-01` | `DNS-01 (10.10.10.10)` | `TCP/53` | `DROP` | `DROP` | `UP` | `50→52` | **PASS** |
| `T-F10a-POS` | `F10` | `DNS-02` | `DNS-01 (10.10.10.10)` | `UDP/53` | `ALLOW` | `ALLOW` | `UP` | `123→124` | **PASS** |
| `T-F10b-POS` | `F10` | `DNS-02` | `DNS-01 (10.10.10.10)` | `TCP/53` | `ALLOW` | `ALLOW` | `UP` | `124→125` | **PASS** |
| `T-F10-NEG1` | `F10` | `WEB-01` | `DNS-01 (10.10.10.10)` | `TCP/53` | `DROP` | `DROP` | `UP` | `52→52` | **PASS** |
| `T-F10-NEG2` | `F10` | `DNS-01` | `DNS-02 (10.10.20.53)` | `TCP/53` | `DROP` | `DROP` | `UP` | `52→52` | **PASS** |
| `T-F11-POS` | `F11` | `APP-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `ALLOW` | `ALLOW` | `UP` | `125→126` | **PASS** |
| `T-F11-NEG1` | `F11` | `PC-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `DROP` | `DROP` | `UP` | `52→54` | **PASS** |
| `T-F11-NEG2` | `F11` | `DB-01` | `APP-01 (10.10.30.20)` | `TCP/8443` | `DROP` | `DROP` | `UP` | `54→54` | **PASS** |
| `T-F11-NEG3` | `F11` | `APP-01` | `VAULT-01 (10.10.40.20)` | `TCP/22` | `DROP` | `DROP` | `UP` | `54→54` | **PASS** |
| `T-F12-POS` | `F12` | `ADMIN-01` | `JUMP-01 (10.10.50.10)` | `TCP/22` | `ALLOW` | `ALLOW` | `UP` | `376→383` | **PASS** |
| `T-F12-NEG` | `F12` | `PC-01` | `JUMP-01 (10.10.50.10)` | `TCP/22` | `DROP` | `DROP` | `UP` | `54→56` | **PASS** |
| `T-F13a-POS` | `F13` | `JUMP-01` | `FW-INTERNAL (10.10.50.1)` | `TCP/22` | `ALLOW` | `ALLOW` | `UP` | `126→127` | **PASS** |
| `T-F13b-POS` | `F13` | `JUMP-01` | `FW-EDGE (10.10.10.1)` | `TCP/22` | `ALLOW` | `ALLOW` | `UP` | `44→45` | **PASS** |
| `T-F13c-POS` | `F13` | `JUMP-01` | `DB-01 (10.10.40.10)` | `TCP/22` | `ALLOW` | `ALLOW` | `UP` | `128→129` | **PASS** |
| `T-F13d-POS` | `F13` | `JUMP-01` | `WEB-01 (10.10.20.10)` | `TCP/22` | `ALLOW` | `ALLOW` | `UP` | `129→130` | **PASS** |
| `T-D01-POS` | `F13` | `JUMP-01` | `FW-EDGE (10.10.10.1)` | `ICMP/0` | `ALLOW` | `ALLOW` | `UP` | `45→46` | **PASS** |
| `T-D02-POS` | `F13` | `JUMP-01` | `FW-INTERNAL (10.10.50.1)` | `ICMP/0` | `ALLOW` | `ALLOW` | `UP` | `131→132` | **PASS** |
| `T-F13-NEG1` | `F13` | `ADMIN-01` | `DB-01 (10.10.40.10)` | `TCP/22` | `DROP` | `DROP` | `UP` | `56→56` | **PASS** |
| `T-F13-NEG2` | `F13` | `ADMIN-01` | `FW-INTERNAL (10.10.50.1)` | `TCP/22` | `DROP` | `DROP` | `UP` | `56→56` | **PASS** |
| `T-D02-NEG` | `F13` | `PC-01` | `FW-INTERNAL (10.10.30.1)` | `ICMP/0` | `DROP` | `DROP` | `UP` | `56→57` | **PASS** |
| `T-F14-POS` | `F14` | `JUMP-01` | `SIEM-01 (10.10.60.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `132→133` | **PASS** |
| `T-F14-NEG1` | `F14` | `PC-01` | `SIEM-01 (10.10.60.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `57→59` | **PASS** |
| `T-F14-NEG2` | `F14` | `ADMIN-01` | `SIEM-01 (10.10.60.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `59→59` | **PASS** |
| `T-F15a-POS` | `F15` | `FW-EDGE` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `ALLOW` | `ALLOW` | `UP` | `133→134` | **PASS** |
| `T-F15b-POS` | `F15` | `FW-INTERNAL` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `ALLOW` | `ALLOW` | `UP` | `134→135` | **PASS** |
| `T-F15-NEG` | `F15` | `PC-01` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `DROP` | `DROP` | `UP` | `59→61` | **PASS** |
| `T-F16a-POS` | `F16` | `DNS-01` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `ALLOW` | `ALLOW` | `UP` | `135→136` | **PASS** |
| `T-F16b-POS` | `F16` | `WEB-01` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `ALLOW` | `ALLOW` | `UP` | `136→137` | **PASS** |
| `T-F16c-POS` | `F16` | `SHARED-01` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `ALLOW` | `ALLOW` | `UP` | `137→138` | **PASS** |
| `T-F16d-POS` | `F16` | `DNS-02` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `ALLOW` | `ALLOW` | `UP` | `138→139` | **PASS** |
| `T-F16-NEG1` | `F16` | `PROXY-01` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `DROP` | `DROP` | `UP` | `61→61` | **PASS** |
| `T-F16-NEG2` | `F16` | `DB-01` | `SIEM-01 (10.10.60.10)` | `TCP/6514` | `DROP` | `DROP` | `UP` | `61→61` | **PASS** |
| `T-F17a-POS` | `F17` | `PC-01` | `HIDS-01 (10.10.60.20)` | `TCP/1514` | `ALLOW` | `ALLOW` | `UP` | `139→140` | **PASS** |
| `T-F17b-POS` | `F17` | `APP-01` | `HIDS-01 (10.10.60.20)` | `TCP/1515` | `ALLOW` | `ALLOW` | `UP` | `140→141` | **PASS** |
| `T-F17-NEG` | `F17` | `WEB-01` | `HIDS-01 (10.10.60.20)` | `TCP/1514` | `DROP` | `DROP` | `UP` | `61→61` | **PASS** |
| `T-F18-PROJ` | `F18` | `SCAN-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `PLANNED_PROJECT` | `N/A` | `—` | **PLANNED** |
| `T-F18-NEG1` | `F18` | `SCAN-01` | `DB-01 (10.10.40.10)` | `TCP/5432` | `DROP` | `DROP` | `UP` | `61→63` | **PASS** |
| `T-F18-NEG2` | `F18` | `SCAN-01` | `JUMP-01 (10.10.50.10)` | `TCP/22` | `DROP` | `DROP` | `UP` | `63→65` | **PASS** |
| `T-F99-POS` | `F99` | `PC-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `ALLOW` | `ALLOW` | `UP` | `141→142` | **PASS** |
| `T-F99-NEG1` | `F99` | `PC-01` | `WEB-01 (10.10.20.10)` | `TCP/9999` | `DROP` | `DROP` | `UP` | `65→67` | **PASS** |
| `T-F99-NEG2` | `F99` | `SIEM-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `67→67` | **PASS** |
| `T-F99-NEG3` | `F99` | `BRANCH-01` | `CLOUD-01 (10.30.10.10)` | `TCP/8443` | `DROP` | `NO_ROUTE` | `UP` | `—` | **PASS** |
| `T-F99-NEG4` | `F99` | `REMOTE-01` | `BRANCH-01 (10.20.10.10)` | `TCP/8443` | `DROP` | `NO_ROUTE` | `UP` | `—` | **PASS** |
| `T-L2-V30-NEG` | `F99` | `PC-01` | `APP-01 (10.10.30.20)` | `TCP/8443` | `DROP` | `DROP` | `UP` | `20→22` | **PASS** |
| `T-L2-V20-NEG` | `F99` | `SHARED-01` | `WEB-01 (10.10.20.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `16→16` | **PASS** |
| `T-L2-V40-NEG` | `F99` | `DB-01` | `VAULT-01 (10.10.40.20)` | `TCP/22` | `DROP` | `DROP` | `UP` | `0→0` | **PASS** |
| `T-L2-V60-NEG` | `F99` | `SCAN-01` | `SIEM-01 (10.10.60.10)` | `TCP/443` | `DROP` | `DROP` | `UP` | `4→6` | **PASS** |
