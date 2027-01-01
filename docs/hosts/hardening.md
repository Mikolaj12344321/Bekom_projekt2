# Wymagania na hosty i utwardzanie

## 1. Zakres

Dokument określa usługi, otwarte porty nasłuchujące i połączenia wychodzące oraz wymagania zabezpieczeń dla wszystkich hostów w infrastrukturze. Reguły komunikacji między strefami egzekwowane przez `FW-EDGE` i `FW-INTERNAL` opisano w [docs/network/firewall.md](../network/firewall.md) oraz w macierzy [docs/flows.csv](../flows.csv).

Ponieważ ruch pomiędzy hostami w tym samym VLAN-ie odbywa się bezpośrednio w warstwie 2 i omija firewall routujący, kontrola połączeń wewnątrz stref (m.in. w `VLAN 30`, `40`, `50` i `60`) jest realizowana lokalnie na hostach przez reguły `nftables` oraz konfigurację samych usług.

## 2. Wymagania wspólne

Poniżej opisano wymagania bazowe projektu. Nie każde ustawienie sysctl i zabezpieczenie procesów zostało niezależnie potwierdzone w PoC; wykonawcze wyniki opisano w [odbiorze końcowym](../final-acceptance.md).

- **Izolacja sieciowa kontenerów:** Lokalne kontenery startują z `network_mode: none` ([compose.yaml](../../compose.yaml)) bez domyślnego mostka Dockera i bez publikowania portów na hoście fizycznym (`ports:`). Ruch przechodzi wyłącznie przez interfejsy `veth` podpięte do odpowiedniego VLAN-u na `br-dmz` lub `br-core`.
- **Parametry jądra (`sysctl`):** Na wszystkich 19 hostach i sensorach przekazywanie pakietów jest wyłączone (`net.ipv4.ip_forward = 0`; włączone wyłącznie na czterech firewallach po załadowaniu `nftables`). W całej infrastrukturze wyłączono IPv6 (`disable_ipv6 = 1`), obsługę `ICMP Redirect` (`accept_redirects = 0`, `send_redirects = 0`), `accept_source_route = 0` oraz włączono `tcp_syncookies = 1`.
- **Minimalizacja uprawnień i obrazów:** Kontenery nie korzystają z trybu `privileged`. Uprawnienie `NET_ADMIN` otrzymują wyłącznie węzły konfigurujące lokalny `nftables`, routing lub interfejsy WireGuard. Obrazy korzystają z określonych wersji bazowych (m.in. `debian:trixie-slim`, `debian:bookworm-slim`) bez zbędnych demonów sieciowych, a procesy robocze usług działają na kontach nieuprzywilejowanych bez powłoki (`/sbin/nologin`).
- **Lokalny filtr pakietów:** Hosty udostępniające usługi sieciowe stosują lokalną politykę `INPUT drop` (z akceptacją `lo` oraz `ESTABLISHED,RELATED` i odrzucaniem `INVALID`), dopuszczając nowe połączenia tylko ze źródeł wskazanych w kartach poniżej. Tam, gdzie proces nasłuchuje na wszystkich interfejsach izolowanego kontenera, ekspozycję ogranicza lokalny firewall i topologia.
- **Dostęp administracyjny SSH:** Port `TCP/22` na zarządzanych hostach lokalnych, `FW-EDGE`, `FW-INTERNAL` oraz interfejsach LAN `FW-BRANCH` (`10.20.10.1`) i `FW-CLOUD` (`10.30.10.1`) przyjmuje połączenia wyłącznie z `JUMP-01` (`10.10.50.10`). Na `JUMP-01` port `TCP/22` jest dostępny tylko z `ADMIN-01` (`10.10.50.20`). W `sshd_config` obowiązuje `PermitRootLogin no`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, uwierzytelnianie kluczem `Ed25519` na konto `admin` oraz `X11Forwarding no`.
- **Szyfrowanie i ochrona kluczy:** Usługi HTTP (`:443`, `:8443`) oraz transport logów (`:6514`) wymagają TLS 1.3 (lub TLS 1.2 z szyframi AEAD) i certyfikatów wystawionych przez lokalne CA. Klucze prywatne mają prawa `0600` i nie są zapisywane w repozytorium Git.

## 3. Specyfikacja usług, portów i zabezpieczeń per host

Odpowiedzi stanowe (`ESTABLISHED,RELATED`) na dozwolone połączenia przychodzące nie są wymieniane jako osobne połączenia wychodzące.

### 3.1. Strefa YELLOW (`VLAN 10` – `10.10.10.0/24`)

#### `DNS-01` (`dns01`, `10.10.10.10/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `UDP/53`, `TCP/53` | Unbound (`bekom.test`) | `DNS-02` (`10.10.20.53`), `PROXY-01` (`10.10.10.20`) | `F10`, lokalny `VLAN 10` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/6514` | `rsyslog` TLS | `SIEM-01` (`10.10.60.10`) | `F16` |

Utwardzanie:
- W `unbound.conf` domyślna odmowa `access-control: 0.0.0.0/0 refuse` i jawne `allow` wyłącznie dla `10.10.20.53/32`, `10.10.10.20/32` oraz `127.0.0.1/32`.
- Włączone opcje `hide-identity: yes`, `hide-version: yes`, `harden-glue: yes`, `use-caps-for-id: yes` oraz zakaz transferów strefowych AXFR.
- Włączone logowanie zapytań (`log-queries: yes`) przesyłane po TLS do `SIEM-01`; proces działa na koncie `unbound`.
- W izolowanym laboratorium brak ruchu upstream do Internetu (w środowisku produkcyjnym wymagany osobny wyjątek egress DoT `TCP/853` do wskazanych resolverów).

#### `PROXY-01` (`proxy01`, `10.10.10.20/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/443` | Nginx Reverse Proxy (HTTPS) | `WAN` (przez DNAT na `FW-EDGE`), `REMOTE-01` (`10.40.10.10`), `BRANCH-01` (`10.20.10.10`), `CLOUD-01` (`10.30.10.10`) | `F02`, `F03` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/443` | Klient HTTPS (upstream) | `WEB-01` (`10.10.20.10`) | `F05` |
| Wyjście | `TCP/8443` | Klient HTTPS | `REMOTE-01` (`10.40.10.10`), `BRANCH-01` (`10.20.10.10`), `CLOUD-01` (`10.30.10.10`) | `F04` |
| Wyjście | `UDP/53`, `TCP/53` | Klient DNS | `DNS-01` (`10.10.10.10`) | Lokalny `VLAN 10` |

Utwardzanie:
- Brak nasłuchu na porcie `TCP/80`; weryfikacja certyfikatu upstream (`proxy_ssl_verify on`) przy połączeniach do `WEB-01` oraz endpointów `:8443`.
- Rozdział dostępu w konfiguracji Nginx: `/public` (oraz `/health`) dostępne z `WAN` i `VPN`, natomiast `/app` ograniczone listą `allow` wyłącznie do adresów VPN (`10.40.10.10/32`, `10.20.10.10/32`, `10.30.10.10/32`) z `deny all` dla `WAN` oraz wymogiem uwierzytelniania kontem `vpn_app_user`.
- Ustawione `server_tokens off`, limit rozmiaru żądania (`client_max_body_size 1m`), ograniczenie metod HTTP do `GET`, `HEAD`, `POST` oraz praca workerów na koncie `nginx`.

### 3.2. Strefa BLUE (`VLAN 20` – `10.10.20.0/24`)

#### `WEB-01` (`web01`, `10.10.20.10/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/443` | Serwer HTTPS | `PROXY-01` (`10.10.10.20`), `PC-01` (`10.10.30.10`), `PC-02` (`10.10.30.11`), w oknie skanowania `SCAN-01` (`10.10.60.40`) | `F05`, `F07`, `F18` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/8443` | Klient HTTPS (`/app`) | `APP-01` (`10.10.30.20`) | `F06` |
| Wyjście | `TCP/6514` | `rsyslog` TLS | `SIEM-01` (`10.10.60.10`) | `F16` |
| Wyjście | `UDP/53`, `TCP/53` | Klient DNS | `DNS-02` (`10.10.20.53`) | Lokalny `VLAN 20` |

Utwardzanie:
- Brak poświadczeń i tras pozwalających na bezpośredni dostęp do `DB-01`; część `/public` serwowana z katalogu tylko do odczytu, a zapytania `/app` przekazywane do `APP-01:8443` po TLS.
- Wyłączone listowanie katalogów (`autoindex off`), `server_tokens off`, proces na koncie `nginx`.
- Lokalny `nftables` odrzuca połączenia na `TCP/443` od pozostałych hostów w `VLAN 20` (`SHARED-01`, `DNS-02`).

#### `SHARED-01` (`shared01`, `10.10.20.20/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/445` | Samba (`smbd`) | `PC-01` (`10.10.30.10`), `PC-02` (`10.10.30.11`), w oknie skanowania `SCAN-01` (`10.10.60.40`) | `F08`, `F18` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/6514` | `rsyslog` TLS | `SIEM-01` (`10.10.60.10`) | `F16` |
| Wyjście | `UDP/53`, `TCP/53` | Klient DNS | `DNS-02` (`10.10.20.53`) | Lokalny `VLAN 20` |

Utwardzanie:
- W `smb.conf` wymuszone `server min protocol = SMB3`, `smb encrypt = required` oraz `server signing = mandatory`.
- Wyłączony NetBIOS (`disable netbios = yes`, brak procesu `nmbd` i nasłuchu na portach `137–139`) oraz obsługa drukarek (`load printers = no`).
- Wyłączony dostęp anonimowy (`map to guest = Never`, `guest ok = no`, `restrict anonymous = 2`); logowanie wyłącznie na konto `smb_user`.
- Lokalny `nftables` blokuje ruch na `TCP/445` z innych hostów w `VLAN 20`.

#### `DNS-02` (`dns02`, `10.10.20.53/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `UDP/53`, `TCP/53` | Unbound (forwarder) | `PC-01`, `PC-02`, `APP-01` (`10.10.30.0/24`), `WEB-01`, `SHARED-01` (`10.10.20.0/24`), w oknie skanowania `SCAN-01` | `F09`, `F18`, lokalny `VLAN 20` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `UDP/53`, `TCP/53` | Przekazywanie DNS | `DNS-01` (`10.10.10.10`) | `F10` |
| Wyjście | `TCP/6514` | `rsyslog` TLS | `SIEM-01` (`10.10.60.10`) | `F16` |

Utwardzanie:
- Praca wyłącznie w trybie `forward-zone` do `10.10.10.10` bez samodzielnej rekurencji zewnętrznej.
- `access-control` zezwala na zapytania wyłącznie z podsieci `10.10.30.0/24`, `10.10.20.0/24` i `127.0.0.1/32`.
- Włączone `hide-identity: yes`, `hide-version: yes`, uruchomienie na koncie `unbound`.

### 3.3. Strefa GREEN (`VLAN 30` – `10.10.30.0/24`)

#### `PC-01` (`pc01`, `10.10.30.10/24`) oraz `PC-02` (`pc02`, `10.10.30.11/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`), w oknie skanowania `SCAN-01` | `F13`, `F18` |
| Wyjście | `TCP/443` | Klient HTTPS | `WEB-01` (`10.10.20.10`) | `F07` |
| Wyjście | `TCP/445` | Klient SMB3 | `SHARED-01` (`10.10.20.20`) | `F08` |
| Wyjście | `UDP/53`, `TCP/53` | Klient DNS | `DNS-02` (`10.10.20.53`) | `F09` |
| Wyjście | `TCP/1514`, `TCP/1515` | Agent Wazuh | `HIDS-01` (`10.10.60.20`) | `F17` |

Utwardzanie:
- Brak jakichkolwiek usług aplikacyjnych nasłuchujących na stacjach klienckich; praca użytkownika na koncie bez uprawnień `root`.
- Lokalny `nftables` odrzuca przychodzące połączenia TCP/UDP z innych hostów w `VLAN 30` (z zachowaniem diagnostycznego `ICMP echo` wewnątrz podsieci testowanego przez `healthcheck.sh`).
- W PoC agent HIDS/EDR monitoruje integralność plików i zdarzenia SSH; dodatkowe funkcje SCA/Syscollector nie są objęte kompletnym odbiorem; w magazynie systemowym zainstalowany certyfikat lokalnego CA.

#### `APP-01` (`app01`, `10.10.30.20/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/8443` | API backendu (HTTPS) | `WEB-01` (`10.10.20.10`), w oknie skanowania `SCAN-01` | `F06`, `F18` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/5432` | Klient PostgreSQL (TLS) | `DB-01` (`10.10.40.10`) | `F11` |
| Wyjście | `UDP/53`, `TCP/53` | Klient DNS | `DNS-02` (`10.10.20.53`) | `F09` |
| Wyjście | `TCP/1514`, `TCP/1515` | Agent Wazuh | `HIDS-01` (`10.10.60.20`) | `F17` |

Utwardzanie:
- Lokalny `nftables` na `APP-01` blokuje połączenia na `TCP/8443` ze stacji `PC-01` i `PC-02` współdzielących `VLAN 30`, dopuszczając wyłącznie `WEB-01` (`10.10.20.10/32`).
- Proces działa na koncie `app_svc`, korzysta z parametryzowanych zapytań SQL oraz łączy się z `DB-01` przez TLS (`sslmode=verify-full`) na koncie `app_reader` o uprawnieniach tylko do odczytu.
- Poświadczenia do bazy przechowywane w pliku runtime z prawami `0400`; host objęty w projekcie monitoringiem agenta HIDS/EDR.

### 3.4. Strefa RED (`VLAN 40` – `10.10.40.0/24`)

#### `DB-01` (`db01`, `10.10.40.10/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/5432` | PostgreSQL (`bekom`) | `APP-01` (`10.10.30.20`) | `F11` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | — | Brak nowych połączeń | Całkowita blokada ruchu inicjowanego z hosta | `F99` |

Utwardzanie:
- W `postgresql.conf` ustawione `listen_addresses = '10.10.40.10'`, `ssl = on`, `ssl_min_protocol_version = 'TLSv1.3'`, `password_encryption = 'scram-sha-256'` oraz logowanie połączeń i błędów autoryzacji.
- W `pg_hba.conf` jedyny wpis sieciowy `hostssl bekom app_reader 10.10.30.20/32 scram-sha-256` i końcowe `reject`; konto `postgres` dostępne wyłącznie przez lokalny socket UNIX.
- Odebrane domyślne prawa `PUBLIC` na schemacie; konto `app_reader` ma wyłącznie prawo `SELECT` na wybranych tabelach.
- Lokalny `nftables` blokuje nowe połączenia wychodzące (`OUTPUT`) oraz ruch z sąsiedniego `VAULT-01` w `VLAN 40`. Skaner `SCAN-01` nie ma dostępu do strefy `RED`.

#### `VAULT-01` (`vault01`, `10.10.40.20/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | — | Brak nowych połączeń | Całkowita blokada ruchu inicjowanego z hosta | `F99` |

Utwardzanie:
- W laboratorium host pełni funkcję węzła kontrolnego potwierdzającego izolację `VLAN 40`; lokalny `nftables` blokuje komunikację z `DB-01` wewnątrz podsieci oraz wszelkie nowe połączenia wychodzące.
- W docelowym wdrożeniu sejfu sekretów (`TCP/8200` mTLS): blokada zrzucania pamięci na dysk (`mlock`, wyłączony swap), szyfrowany magazyn danych i pełny dziennik audytowy pobrań sekretów.

### 3.5. Strefa MGMT (`VLAN 50` – `10.10.50.0/24`)

#### `ADMIN-01` (`admin01`, `10.10.50.20/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | — | Brak usług sieciowych | Wszystkie nowe połączenia przychodzące odrzucane | `F99` |
| Wyjście | `TCP/22` | Klient SSH | `JUMP-01` (`10.10.50.10`) | `F12` |

Utwardzanie:
- Brak uruchomionego `sshd` i innych procesów nasłuchujących; brak dostępu do sieci zewnętrznej.
- Lokalny filtr `OUTPUT` dopuszcza inicjowanie ruchu wyłącznie do `JUMP-01:22`, co wymusza przejście każdej sesji administracyjnej przez bastion.
- Indywidualne klucze prywatne SSH operatorów zabezpieczone hasłem.

#### `JUMP-01` (`jump01`, `10.10.50.10/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/22` | OpenSSH (bastion) | `ADMIN-01` (`10.10.50.20`) | `F12` |
| Wyjście | `TCP/22` | Klient / `ProxyJump` SSH | 14 zarządzanych hostów lokalnych, `FW-EDGE` (`10.10.10.1`), `FW-INTERNAL` (`10.10.50.1`), `FW-BRANCH` (`10.20.10.1`), `FW-CLOUD` (`10.30.10.1`) | `F13` |
| Wyjście | `TCP/443` | Dostęp do panelu SIEM | `SIEM-01` (`10.10.60.10`) | `F14` |
| Wyjście | `ICMP echo-request` | Diagnostyka | `FW-EDGE` (`10.10.10.1`), `FW-INTERNAL` (`10.10.50.1`) | `F13` |

Utwardzanie:
- Lokalny `nftables` na `JUMP-01` wpuszcza na `TCP/22` wyłącznie adres `10.10.50.20/32` (`ADMIN-01`).
- W `sshd_config` ustawione `AllowAgentForwarding no` (korzystanie z `ssh -J` bez przechowywania i przekazywania kluczy na bastionie), `PermitOpen` ograniczone do `10.10.60.10:443` i zarządzanych portów `22`, `ClientAliveInterval 300`, `ClientAliveCountMax 1` oraz `LogLevel VERBOSE`.
- Zakaz przechowywania kluczy prywatnych do serwerów docelowych na dysku `JUMP-01`.

### 3.6. Strefa SOC (`VLAN 60` – `10.10.60.0/24`)

#### `SIEM-01` (`siem01`, `10.10.60.10/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/6514` | Kolektor `rsyslog` TLS | `FW-EDGE` (`10.10.10.1`), `FW-INTERNAL` (`10.10.60.1`), `DNS-01`, `WEB-01`, `SHARED-01`, `DNS-02`, `HIDS-01`, `NIDS-01` | `F15`, `F16` |
| Nasłuch | `TCP/443` | Panel WWW SIEM (HTTPS) | `JUMP-01` (`10.10.50.10`) | `F14` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | — | Brak wyjść między strefami | Telemetria przesyłana wyłącznie jednokierunkowo do `SIEM-01` | `F99` |

Utwardzanie:
- Lokalny `nftables` na `SIEM-01` dopuszcza do portu `TCP/443` oraz `TCP/22` wyłącznie `JUMP-01` (`10.10.50.10/32`), blokując dostęp do panelu z pozostałych hostów w `VLAN 60` (`HIDS-01`, `NIDS-01`, `SCAN-01`).
- Brak publikacji portów panelu i indeksów na hoście fizycznym.
- Szyfrowanie TLS na `TCP/6514`, limity rozmiaru komunikatów; automatyczna retencja i rotacja pełnej historii są wymaganiami docelowymi.

#### `HIDS-01` (`hids01`, `10.10.60.20/24` – wdrożony)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/1514`, `TCP/1515` | Wazuh Manager | `PC-01` (`10.10.30.10`), `PC-02` (`10.10.30.11`), `APP-01` (`10.10.30.20`) | `F17` |
| Nasłuch | `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/6514` | Eksport alertów TLS | `SIEM-01` (`10.10.60.10`) | `F16` |

Utwardzanie:
- Rejestracja agentów na porcie `1515` chroniona przez TLS z weryfikacją certyfikatu managera i hasłem enrollmentu; po rejestracji agent otrzymuje indywidualny klucz; wyłączone zdalne wykonywanie dowolnych poleceń z serwera na agentach.

#### `NIDS-01` (`nids01`, `10.10.60.30/24` – wdrożony)

| Kierunek | Interfejs / port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `eth0`: `TCP/22` | OpenSSH | `JUMP-01` (`10.10.50.10`) | `F13` |
| Nasłuch | `mon0`, `mon1` (bez IP) | Suricata (`promisc`) | Pasywna kopia ruchu z `VLAN 10` (`br-dmz`) i `VLAN 20` (`br-core`) | Pasywny L2 |
| Wyjście | `eth0`: `TCP/6514` | Eksport alertów `EVE JSON` TLS | `SIEM-01` (`10.10.60.10`) | `F16` |

Utwardzanie:
- Interfejsy monitorujące `mon0` i `mon1` nie mają adresów IPv4/IPv6, mają wyłączone ARP (`arp off`) i zablokowane nadawanie pakietów (`TX`), a `ip_forward = 0` wyklucza mostkowanie ruchu między monitorowanymi segmentami.
- Proces Suricata po otwarciu gniazd działa na nieuprzywilejowanym koncie `suricata`.

#### `SCAN-01` (`scan01`, `10.10.60.40/24` – projekt)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/22` | OpenSSH (admin; panel Greenbone tylko projekt) | `JUMP-01` (`10.10.50.10`) | `F13` |
| Wyjście | `TCP/UDP` (profil skanu) | Greenbone / OpenVAS | Podsieci `BLUE` (`10.10.20.0/24`) i `GREEN` (`10.10.30.0/24`) w oknie serwisowym | `F18` |

Utwardzanie:
- Docelowy panel WWW skanera bindowany wyłącznie do `127.0.0.1:9392` (brak otwartego portu HTTP/HTTPS na `eth0`); jego przekierowanie wymaga odrębnej, zatwierdzonej konfiguracji SSH.
- Zakaz skanowania RED/MGMT jest egzekwowany przez politykę sieciową; lista wykluczeń i safe_checks to wymagania przyszłej konfiguracji Greenbone.

### 3.7. Lokalizacje zdalne i dostęp zdalny

#### `BRANCH-01` (`branch01`, `10.20.10.10/24`) oraz `CLOUD-01` (`cloud01`, `10.30.10.10/24`)

| Kierunek | Protokół i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `TCP/8443` | Usługa zwrotna HTTPS | `PROXY-01` (`10.10.10.20`) przez tunel Site-to-Site VPN | `F04` |
| Wyjście | `TCP/443` | Klient HTTPS | `PROXY-01` (`10.10.10.20`) przez tunel Site-to-Site VPN | `F03` |

Utwardzanie:
- Hosty znajdują się w lokalnych segmentach (`VLAN 110` i `VLAN 210`) za `FW-BRANCH` i `FW-CLOUD`, bez bezpośredniego interfejsu w `WAN`.
- Lokalny filtr hostowy wpuszcza na `TCP/8443` wyłącznie `10.10.10.20/32`; centralny `JUMP-01` nie ma dostępu SSH do hostów zdalnych.

#### `REMOTE-01` (`remote01`, `eth0: 192.0.2.40/24`, `wg0: 10.40.10.10/32`)

| Kierunek | Interfejs i port | Usługa | Źródło lub cel | Przepływ |
|---|---|---|---|---|
| Nasłuch | `eth0` (`WAN`): brak TCP | Klient WireGuard (pakiety powrotne UDP) | `FW-EDGE` (`192.0.2.10:51822`) | `F01` |
| Nasłuch | `wg0`: `TCP/8443` | Usługa zwrotna HTTPS | `PROXY-01` (`10.10.10.20`) | `F04` |
| Wyjście | `eth0`: `UDP/51822` | Tunel WireGuard | `FW-EDGE` (`192.0.2.10`) | `F01` |
| Wyjście | `wg0`: `TCP/443` | Klient HTTPS | `PROXY-01` (`10.10.10.20`) | `F03` |

Utwardzanie:
- Lokalny `nftables` odrzuca wszelkie połączenia przychodzące na `eth0` poza ruchem powrotnym WireGuard z `192.0.2.10:51822`; port `TCP/8443` nasłuchuje wyłącznie na `10.40.10.10` dla `PROXY-01`.
- W konfiguracji WireGuard `AllowedIPs` ograniczone do `10.40.10.1/32, 10.10.10.20/32`; prywatny klucz peera z prawami `0600`.

### 3.8. Ruch lokalny firewalli (`FW-EDGE`, `FW-INTERNAL`, `FW-BRANCH`, `FW-CLOUD`)

Poza przekazywaniem pakietów w łańcuchu `FORWARD` (opisanym w [docs/network/firewall.md](../network/firewall.md)), płaszczyzna lokalna samych firewalli dopuszcza wyłącznie następujące porty:

| Urządzenie | Porty przychodzące `INPUT` | Połączenia wychodzące `OUTPUT` | Wymagania utwardzania hosta firewalla |
|---|---|---|---|
| `FW-EDGE` | `wan0`: `UDP/51820` (z `192.0.2.20`), `UDP/51821` (z `192.0.2.30`), `UDP/51822`; `dmz0`: `TCP/22` i `ICMP` z `JUMP-01` | `wan0`: `UDP` z portów `51820–51822`; `dmz0`: `TCP/6514` (`10.10.10.1` → `SIEM-01`); błędy `ICMP` | Polityka `INPUT/FORWARD/OUTPUT drop`, łańcuch `antispoof` na `wan0`, `dmz0` i `wg-*`, brak SSH od strony `WAN` i VPN, logowanie `NFLOG` gr. 10 z limitem `20/s`. |
| `FW-INTERNAL` | `lan0.50` (`10.10.50.1`): `TCP/22` i `ICMP` wyłącznie z `JUMP-01` (brak SSH na `dmz0` `10.10.10.254` i pozostałych interfejsach) | `lan0.60`: `TCP/6514` (`10.10.60.1` → `SIEM-01`); błędy `ICMP` | Polityka `INPUT/FORWARD/OUTPUT drop`, łańcuch `antispoof` na `dmz0` i `lan0.20–60`, trunk ograniczony do `VLAN 20–60`, logowanie `NFLOG` gr. 20. |
| `FW-BRANCH` | `wan0`: `UDP` WireGuard z `192.0.2.10:51820`; `lan0` (`10.20.10.1` z tunelu): `TCP/22` z `JUMP-01` | `wan0`: `UDP/51820` → `192.0.2.10`; błędy `ICMP` | Polityka `drop`, brak SSH na `wan0` i od strony `BRANCH-01`, `AllowedIPs` ograniczone do `10.255.1.1/32`, `10.10.10.0/24` i `10.10.50.0/24`. |
| `FW-CLOUD` | `wan0`: `UDP` WireGuard z `192.0.2.10:51821`; `lan0` (`10.30.10.1` z tunelu): `TCP/22` z `JUMP-01` | `wan0`: `UDP/51821` → `192.0.2.10`; błędy `ICMP` | Polityka `drop`, brak SSH na `wan0` i od strony `CLOUD-01`, `AllowedIPs` ograniczone do `10.255.2.1/32`, `10.10.10.0/24` i `10.10.50.0/24`. |

## 4. Scenariusze weryfikacji zabezpieczeń hostów

Kontrole sieciowe i parametry kontenerów bazowych są sprawdzane przez [scripts/healthcheck.sh](../../scripts/healthcheck.sh) (wyniki bazowe w `evidence/bekom-03/` i `evidence/bekom-04/`), natomiast zabezpieczenia usług podlegają weryfikacji po uruchomieniu poszczególnych kontenerów:

| Obszar kontroli | Sposób sprawdzenia | Oczekiwany wynik |
|---|---|---|
| Tryb sieciowy i adresacja hostów | `scripts/healthcheck.sh` (`docker inspect`, `ip -4 addr`, `ip route`) | Wszystkie lokalne kontenery działają z `network_mode=none`, przypisanymi adresami z `docs/addressing.csv` i trasą `10.10.0.0/16` w strefie `YELLOW`. |
| Wyłączenie routingu i IPv6 na hostach | `docker exec <host> sysctl net.ipv4.ip_forward net.ipv6.conf.all.disable_ipv6` | Wartości `ip_forward = 0` oraz `disable_ipv6 = 1` na wszystkich hostach poza czterema firewallami. |
| Otwarte porty i brak publikacji na hoście | `docker ps --format '{{.Names}} {{.Ports}}'` oraz `docker exec <host> ss -tulnp` | Brak opublikowanych portów na hoście fizycznym; wewnątrz kontenerów nasłuchują wyłącznie porty wyszczególnione w sekcji 3. |
| Uprawnienia procesów usługowych | `docker exec <host> ps -eo user,comm` | Procesy robocze (`nginx`, `unbound`, `postgres`, `app`, `smbd`) działają na kontach nieuprzywilejowanych, a nie jako `root`. |
| Kontrola dostępu `/public` i `/app` na `PROXY-01` | Żądania `curl` do `/public` i `/app` z `WAN` oraz z tunelu VPN (bez logowania i z kontem `vpn_app_user`) | Z `WAN` działa tylko `/public`, a `/app` zwraca `403`; z `VPN` dostęp do `/app` wymaga poprawnego uwierzytelnienia (`401` bez danych, `200` po zalogowaniu). |
| Izolacja `APP-01:8443` wewnątrz `VLAN 30` | Próba połączenia `curl` do `https://10.10.30.20:8443/health` z `WEB-01` oraz z `PC-01` | Połączenie z `WEB-01` zwraca `200 OK`, natomiast połączenie z `PC-01` (ten sam VLAN) jest blokowane przez lokalny `nftables` na `APP-01`. |
| Ograniczenie uprawnień `app_reader` na `DB-01` | Z `APP-01` wykonanie `SELECT` oraz próba `INSERT` / `DROP TABLE`; próba logowania po sieci na `postgres` | Zapytanie `SELECT` działa; operacje zapisu kończą się błędem braku uprawnień, a zdalne logowanie na `postgres` jest odrzucane przez `pg_hba.conf`. |
| Konfiguracja SMB3 na `SHARED-01` | Próba połączenia anonimowego `smbclient -N` oraz połączenia z kontem `smb_user` z `PC-01`; kontrola portów `137–139` | Dostęp anonimowy odrzucony, połączenie uwierzytelnione szyfrowane SMB3 działa, porty NetBIOS nie nasłuchują. |
| Ukrycie wersji i ACL na `DNS-01` i `DNS-02` | Zapytanie o rekord `bekom.test` i `TXT CHAOS version.bind` z `PC-01` do `DNS-02` oraz bezpośrednio do `DNS-01` | `DNS-02` rozwiązuje nazwę i nie ujawnia wersji; bezpośrednie zapytanie `PC-01` → `DNS-01` jest odrzucane na `FW-INTERNAL`. |
| Dostęp administracyjny SSH | Próba logowania SSH do hosta zarządzanego z `JUMP-01` (kluczem) oraz z `PC-01`, `WAN` lub hasłem | Działa wyłącznie ścieżka `ADMIN-01` → `JUMP-01` → cel z kluczem `admin`; pozostałe próby są blokowane. |
| Ochrona panelu `SIEM-01:443` w `VLAN 60` | Połączenie do `https://10.10.60.10:443` z `JUMP-01` oraz z `SCAN-01` / `HIDS-01` | Połączenie z `JUMP-01` jest akceptowane, a z pozostałych hostów w `VLAN 60` odrzucane przez lokalny filtr `SIEM-01`. |
| Brak sekretów w repozytorium | Kontrola `git status` i śledzonych plików pod kątem kluczy oraz plików `.env` | Brak kluczy prywatnych, certyfikatów PFX i jawnych haseł w historii i drzewie roboczym repozytorium. |
