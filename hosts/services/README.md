# Usługi biznesowe (`hosts/services/`)

Moduł dostarcza pięć kontenerowych usług aplikacyjnych i plikowych zgodnych z adresacją i macierzą przepływów:

- **`PROXY-01` (`proxy01`, `10.10.10.20`, `VLAN 10 YELLOW`, `TCP/443`)** – brzegowe reverse proxy HTTPS (Nginx) publikujące zasób `/public` dla ruchu z `WAN` i `VPN` oraz chroniące `/app` listą dozwolonych źródeł VPN (`10.40.10.10`, `10.20.10.10`, `10.30.10.10`) i wymogiem uwierzytelniania kontem `vpn_app_user`.
- **`WEB-01` (`web01`, `10.10.20.10`, `VLAN 20 BLUE`, `TCP/443`)** – serwer WWW (Nginx HTTPS) serwujący statyczną część `/public`, endpoint `/health` oraz przekazujący żądania `/app` po zweryfikowanym TLS do `APP-01:8443`.
- **`APP-01` (`app01`, `10.10.30.20`, `VLAN 30 GREEN`, `TCP/8443`)** – backend aplikacji biznesowej działający na nieuprzywilejowanym koncie `app_svc`, odczytujący rekordy z `DB-01:5432` po połączeniu PostgreSQL z weryfikacją certyfikatu CA (`sslmode=verify-full`).
- **`DB-01` (`db01`, `10.10.40.10`, `VLAN 40 RED`, `TCP/5432`)** – serwer PostgreSQL 17 z bazą `bekom`, syntetycznymi rekordami w tabeli `public.service_records`, wymuszonym TLS 1.3 w `pg_hba.conf` wyłącznie dla adresu `10.10.30.20/32` oraz kontem `app_reader` ograniczonym wyłącznie do instrukcji `SELECT`.
- **`SHARED-01` (`shared01`, `10.10.20.20`, `VLAN 20 BLUE`, `TCP/445`)** – serwer plików Samba z wymuszonym protokołem SMB3 i szyfrowaniem (`smb encrypt = required`), wyłączonym NetBIOS (`137–139`), zablokowanym dostępem anonimowym i uwierzytelnianiem kontem `smb_user`.

## 1. Struktura katalogu

```text
hosts/services/
├── .gitignore                        # wyklucza lokalny katalog .runtime/ (CA, klucze, hasła)
├── compose.yaml                      # tryb docelowy network_mode: none pod integrację z VLAN-ami
├── compose-dev.yaml                  # tymczasowa sieć Docker z adresacją kontraktową do pracy lokalnej
├── common/
│   └── sshd_config                   # dostęp SSH wyłącznie dla admin@10.10.50.10
├── proxy/
│   ├── Dockerfile                    # bekom/service-proxy:1.0
│   ├── entrypoint.sh
│   ├── nginx.conf                    # rozdział /public i /app (allow VPN + auth_basic + TLS upstream)
│   └── nftables.conf                 # firewall hostowy PROXY-01
├── web/
│   ├── Dockerfile                    # bekom/service-web:1.0
│   ├── entrypoint.sh
│   ├── nginx.conf                    # statyczny /public oraz proxy /app -> 10.10.30.20:8443
│   ├── nftables.conf                 # firewall hostowy WEB-01
│   └── public/index.html
├── app/
│   ├── Dockerfile                    # bekom/service-app:1.0
│   ├── entrypoint.sh
│   ├── server.py                     # API HTTPS 8443 (/health, /app -> SELECT z DB-01)
│   └── nftables.conf                 # firewall hostowy APP-01 (blokada PC-01/PC-02 w VLAN 30)
├── db/
│   ├── Dockerfile                    # bekom/service-db:1.0
│   ├── entrypoint.sh
│   ├── init-bekom.sql                # schemat i syntetyczne dane w bazie bekom
│   ├── pg_hba.conf                   # hostssl bekom app_reader 10.10.30.20/32 scram-sha-256
│   └── nftables.conf                 # firewall hostowy DB-01 (INPUT tylko APP-01/JUMP-01, OUTPUT drop)
├── shared/
│   ├── Dockerfile                    # bekom/service-shared:1.0
│   ├── entrypoint.sh
│   ├── smb.conf                      # SMB3, szyfrowanie, brak NetBIOS i brak gościa
│   └── nftables.conf                 # firewall hostowy SHARED-01
├── scripts/
│   ├── init-runtime.sh               # generowanie lokalnego CA, certyfikatów SAN i losowych haseł
│   ├── build.sh                      # inicjalizacja runtime + budowa 5 obrazów
│   └── apply-service-firewalls.sh    # ładowanie reguł nftables i sysctl przez nsenter
└── tests/
    └── test-services.sh              # testy startu w network_mode: none oraz pełnego łańcucha usług
```

## 2. Lokalne PKI i poświadczenia uruchomieniowe

W repozytorium ani w warstwach obrazów Docker nie ma żadnych kluczy prywatnych, haseł ani plików `.env`. Przed pierwszym uruchomieniem skrypt `./hosts/services/scripts/init-runtime.sh` generuje w ignorowanym przez Gita katalogu `hosts/services/.runtime/`:

- lokalny urząd certyfikacji `BEKOM Lab Root CA` (`pki/ca.crt`, `pki/ca.key`),
- certyfikaty serwerowe z rozszerzeniami SAN (nazwy `*.bekom.test` oraz adresy IP z `docs/addressing.csv`) dla `proxy01`, `web01`, `app01` i `db01`,
- losowe hasła w `secrets/` dla kont `app_reader` (PostgreSQL), `vpn_app_user` (`proxy_htpasswd` bcrypt) oraz `smb_user` (Samba).

## 3. Uruchamianie i testowanie

Budowanie wszystkich obrazów:

```bash
./hosts/services/scripts/build.sh
```

Samodzielne uruchomienie całego łańcucha na tymczasowej sieci Docker (z zachowaniem docelowych adresów IP `10.10.10.20`, `10.10.20.10`, `10.10.20.20`, `10.10.30.20`, `10.10.40.10`):

```bash
./hosts/services/scripts/init-runtime.sh
docker compose -f hosts/services/compose-dev.yaml up -d
```

Zatrzymanie środowiska deweloperskiego:

```bash
docker compose -f hosts/services/compose-dev.yaml down
```

Pełny zestaw testów automatycznych (start w `network_mode: none` + testy pozytywne i negatywne całego łańcucha HTTPS/PostgreSQL/SMB3):

```bash
./hosts/services/tests/test-services.sh
```

## 4. Wyniki weryfikacji i materiały dowodowe

Wykonano budowę wszystkich pięciu obrazów, weryfikację startu i nasłuchu w `network_mode: none` oraz testy end-to-end łańcucha TLS, separacji `/public` i `/app`, uprawnień `app_reader`, SMB3 oraz firewalli hostowych (`54/54 PASS`). Artefakty zapisano w `evidence/bekom-18/`:

- `evidence/bekom-18/test-results.txt` – pełny zapis przebiegu 54 testów pozytywnych i negatywnych;
- `evidence/bekom-18/app-chain-response.json` – odpowiedź JSON zwrócona przez pełny czterowarstwowy łańcuch TLS (`VPN` → `PROXY-01` → `WEB-01` → `APP-01` → `DB-01`);
- `evidence/bekom-18/listening-ports.txt` – wykaz otwartych gniazd (`ss -tulnp`) we wszystkich pięciu kontenerach uruchomionych w `network_mode: none`;
- `evidence/bekom-18/nftables-services.txt` – załadowane zestawy reguł `table inet bekom_host` wraz ze stanem liczników pakietów po wykonaniu testów.

Opis architektury łańcucha usług oraz zarządzania certyfikatami znajduje się w [docs/hosts/services.md](../../docs/hosts/services.md).
