# Architektura usług biznesowych i łańcucha aplikacyjnego

## 1. Przegląd i przepływ danych

Warstwa usług biznesowych jest rozdzielona pomiędzy cztery strefy o rosnącym poziomie ochrony (`YELLOW`, `BLUE`, `GREEN`, `RED`), tak aby żaden host wystawiony na kontakt ze światem zewnętrznym nie miał bezpośredniego dostępu do bazy danych:

```mermaid
flowchart LR
    WAN["Klient WAN"] -->|"F02: HTTPS 443 (/public)"| PROXY["PROXY-01 (10.10.10.20) - Nginx TLS"]
    VPN["Klient VPN (REMOTE / BRANCH / CLOUD)"] -->|"F03: HTTPS 443 (/public, /app)"| PROXY
    PROXY -->|"F05: HTTPS 443 (TLS verify)"| WEB["WEB-01 (10.10.20.10) - Nginx TLS"]
    PC["PC-01, PC-02 (VLAN 30)"] -->|"F07: HTTPS 443"| WEB
    PC -->|"F08: SMB3 TCP/445"| SHARED["SHARED-01 (10.10.20.20) - Samba SMB3"]
    WEB -->|"F06: HTTPS 8443 (TLS verify)"| APP["APP-01 (10.10.30.20) - Backend API"]
    APP -->|"F11: PostgreSQL TLS TCP/5432 (app_reader SELECT)"| DB["DB-01 (10.10.40.10) - PostgreSQL 17"]
```

*(Uwaga: komunikacja pomiędzy strefami przechodzi przez firewalle `FW-EDGE` oraz `FW-INTERNAL`, a wewnątrz poszczególnych VLAN-ów jest dodatkowo ograniczana przez firewalle hostowe `nftables`).*

## 2. Kontrakty i zabezpieczenia poszczególnych usług

| Host | Strefa (`VLAN`) | Usługa i port | Konto procesu | Kluczowe mechanizmy ochronne |
|---|---|---|---|---|
| `PROXY-01` (`10.10.10.20`) | `YELLOW (10)` | Nginx Reverse Proxy (`TCP/443`) | `nginx` | Brak portu `80`; `/public` dostępny dla `WAN` i `VPN`; `/app` chroniony koniunkcją (`satisfy all`) listy IP źródeł VPN (`10.40.10.10`, `10.20.10.10`, `10.30.10.10`) oraz uwierzytelniania `vpn_app_user`; weryfikacja certyfikatu `WEB-01` (`proxy_ssl_verify on`). |
| `WEB-01` (`10.10.20.10`) | `BLUE (20)` | Serwer WWW (`TCP/443`) | `nginx` | Część `/public` serwowana wyłącznie ze statycznych plików bez połączenia z backendem; tylko ścieżka `/app` wywołuje `APP-01:8443` po zweryfikowanym TLS; filtr `nftables` blokuje ruch na `443` od sąsiednich serwerów w `VLAN 20`. |
| `APP-01` (`10.10.30.20`) | `GREEN (30)` | Backend API (`TCP/8443`) | `app_svc` | Lokalny `nftables` wpuszcza na `TCP/8443` wyłącznie `WEB-01` (`10.10.20.10`) i skaner w oknie zmian, blokując stacje `PC-01` i `PC-02` z tego samego `VLAN 30`; sesja do bazy w trybie `readonly=True` oraz `sslmode=verify-full`. |
| `DB-01` (`10.10.40.10`) | `RED (40)` | PostgreSQL 17 (`TCP/5432`, baza `bekom`) | `postgres` | Wymuszenie TLS 1.3; w `pg_hba.conf` jedyny wpis sieciowy `hostssl bekom app_reader 10.10.30.20/32 scram-sha-256` (konto `postgres` zablokowane po sieci); konto `app_reader` ma wyłącznie `SELECT` na `public.service_records`; całkowita blokada `OUTPUT` nowych połączeń z `DB-01`. |
| `SHARED-01` (`10.10.20.20`) | `BLUE (20)` | Samba (`TCP/445`, udział `[office]`) | `smbd` (`smb_user`) | Wyłącznie `TCP/445` (`disable netbios = yes`, brak portów `137–139`), `server min protocol = SMB3`, `smb encrypt = required`, `map to guest = Never`, dostęp wyłącznie po uwierzytelnieniu na konto `smb_user` ze stacji `PC-01` i `PC-02`. |

## 3. Zarządzanie certyfikatami i poświadczeniami

1. Wszystkie cztery połączenia TLS w łańcuchu aplikacyjnym (`Klient` → `PROXY-01` → `WEB-01` → `APP-01` → `DB-01`) korzystają z certyfikatów X.509 v3 podpisanych przez wspólne lokalne `BEKOM Lab Root CA`, zawierających zarówno nazwy domenowe `*.bekom.test`, jak i adresy IP w polu `subjectAltName`.
2. Klucz prywatny CA, klucze serwerów oraz losowo generowane hasła (`app_reader`, `vpn_app_user`, `smb_user`) powstają lokalnie przez `hosts/services/scripts/init-runtime.sh` w katalogu `.runtime/` wykluczonym z repozytorium Git i są montowane do kontenerów w trybie tylko do odczytu (`:ro`), a następnie kopiowane w pamięci `/run` z restrykcyjnymi uprawnieniami właściciela usługi (`0400`/`0600`).
