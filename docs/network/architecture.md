# Architektura sieciowa BEKOM – wariant A

**Zakres:** ARCH.2–ARCH.5, uzupełniająco ARCH.7, ARCH.10 i ARCH.11. Stan po integracji: 1 stycznia 2027 r. (c3e9a49).

## 1. Cel i zakres

Projekt nowego biura przedsiębiorstwa działającego hybrydowo obejmuje lokalne strefy bezpieczeństwa, drugie biuro, chmurę oraz pracowników zdalnych. Przyjęto segmentację IEEE 802.1Q, dwa lokalne firewalle stanowe, pośrednictwo aplikacyjne i domyślną odmowę komunikacji. Rozwiązanie laboratoryjne wykorzystuje Docker Compose, Linux Bridge, veth, przestrzenie nazw sieciowych oraz nftables. Wdrożono centralę, VPN, usługi biznesowe, SIEM, HIDS i pasywny NIDS; Greenbone i usługa sejfu pozostają projektowe. W dalszej części **R** oznacza regułę istniejącą w konfiguracji, **P** wymaganie projektowane lub niekompletne. R nie oznacza potwierdzenia działania usługi.

## 2. Topologia

```mermaid
flowchart TB
 W((WAN)) --- E[FW-EDGE]
 W --- B[FW-BRANCH]
 W --- C[FW-CLOUD]
 W --- R[REMOTE-01]
 B --- BH[BRANCH-01]
 C --- CH[CLOUD-01]
 B <-.->|WireGuard S2S| E
 C <-.->|WireGuard S2S| E
 R <-.->|Remote Access VPN| E
 E --- D[SW-DMZ / VLAN 10]
 D --- DNS[DNS-01]
 D --- P[PROXY-01]
 D --- I[FW-INTERNAL]
 I ---|Trunk 20–60| S[SW-CORE]
 S --- BL[BLUE: WEB, SHARED, DNS-02]
 S --- G[GREEN: PC-01, PC-02, APP]
 S --- RD[RED: DB, VAULT]
 S --- M[MGMT: ADMIN, JUMP]
 S --- SOC[SOC: SIEM, HIDS, NIDS, SCAN]
 classDef yellow fill:#fff0a3,color:#222,stroke:#b7950b
 classDef blue fill:#cce5ff,color:#222,stroke:#2874a6
 classDef green fill:#c8e6c9,color:#222,stroke:#388e3c
 classDef red fill:#ffcdd2,color:#222,stroke:#c62828
 classDef mgmt fill:#e1bee7,color:#222,stroke:#7b1fa2
 classDef soc fill:#ffe0b2,color:#222,stroke:#ef6c00
 class D,DNS,P yellow
 class BL blue
 class G green
 class RD red
 class M mgmt
 class SOC soc
```

Linie przerywane oznaczają działające logiczne tunele, nie dodatkowe fizyczne łącza. WAN jest symulowany przez br-wan i nie jest połączony z fizyczną siecią hosta. W pełnym PoC działają FW-EDGE, FW-INTERNAL, 16 lokalnych hostów, odizolowany manager korelacji SIEM oraz pięć kontenerów lokalizacji zdalnych. Drugie biuro i chmura mają osobne segmenty; tunele nie tworzą wspólnej domeny rozgłoszeniowej.

```mermaid
flowchart LR
 W[br-wan] ---|wan0| E[FW-EDGE]
 E ---|dmz0 access 10| D[br-dmz]
 D ---|access 10| H[DNS-01 i PROXY-01]
 D ---|dmz0 access 10| I[FW-INTERNAL]
 I ---|lan0 tagged 20,30,40,50,60| C[br-core]
 C ---|access 20| B[3 hosty BLUE]
 C ---|access 30| G[3 hosty GREEN]
 C ---|access 40| R[2 hosty RED]
 C ---|access 50| M[2 hosty MGMT]
 C ---|access 60| S[4 hosty SOC]
```

## 3. Strefy i model zaufania (ARCH.2)

| Strefa | Przeznaczenie | Model zaufania i uzasadnienie |
|---|---|---|
| WAN | Transport zewnętrzny | Niezaufany; wyłącznie jawnie publikowane usługi i VPN |
| YELLOW | DMZ, DNS główny, reverse proxy | Niskie zaufanie; kontakt z zewnętrznymi lokalizacjami, brak bezpośredniego dostępu do GREEN i RED |
| BLUE | WWW, współdzielone pliki, DNS przekazujący | Ograniczone zaufanie; usługi dostępne z innych stref na wybranych portach |
| GREEN | Stanowiska i backend aplikacji | Ograniczone zaufanie; potencjalne przejęcie stacji, dostęp do RED tylko dla APP |
| RED | Baza danych i magazyn zasobów krytycznych | Najwyższa krytyczność; minimalna ekspozycja, brak nowych połączeń do innych stref poza zatwierdzonymi wyjątkami |
| MGMT | ADMIN i JUMP | Uprzywilejowana, nie bezwarunkowo zaufana; dostęp administracyjny wyłącznie przez JUMP |
| SOC | SIEM, HIDS, NIDS, skaner | Wysoka krytyczność integralności; tylko telemetria, administracja i zatwierdzone skanowanie |
| BRANCH | Drugie biuro | Zewnętrzna strefa firmowa; VPN nie znosi ograniczeń dostępu |
| CLOUD | Zasoby chmurowe | Odrębna granica zaufania, VPN i filtracja |
| REMOTE | Pracownik zdalny | Uwierzytelniony peer VPN, ale niezaufany host; dostęp aplikacyjny przez DMZ |

Granice zaufania przebiegają na FW-EDGE, FW-INTERNAL, firewallach zdalnych oraz na poziomie usług i hostów. YELLOW stanowi DMZ pomiędzy dwoma lokalnymi firewallami. MGMT i SOC są dodatkowymi strefami funkcjonalnymi. Ruch wewnątrz jednego VLAN-u nie przechodzi przez router, dlatego wymaga kontroli hostowej. Wysoka krytyczność nie oznacza automatycznego zaufania do źródła ruchu.

## 4. Punkty egzekwowania polityki (ARCH.3)

| Punkt | Lokalizacja i funkcja | Stan |
|---|---|---|
| FW-EDGE | WAN–YELLOW; DNAT, filtracja, terminacja VPN | R |
| FW-INTERNAL | YELLOW–BLUE/GREEN/RED/MGMT/SOC; routing między VLAN i filtracja | R |
| SW-DMZ, SW-CORE | Separacja L2, dozwolone VLAN na portach | R |
| FW-BRANCH, FW-CLOUD | Granice zdalnych LAN i WAN, terminacja S2S | R |
| WireGuard | Uwierzytelnianie peerów i ograniczenia AllowedIPs | R |
| PROXY-01, WEB-01 | Pośrednictwo HTTP(S), osobne sesje, autoryzacja zasobów | R |
| JUMP-01 | Kontrola sesji administracyjnych, klucze SSH, brak routingu | R |
| Firewalle hostowe | Kontrola ruchu wewnątrz VLAN, ochrona portów zarządzania | R |
| APP-01, DB-01 | Autoryzacja aplikacyjna i ograniczone konto bazy | R |
| SIEM/HIDS/NIDS | Detekcja i monitoring; nie zastępują firewalli | R |
| SCAN | Skaner Greenbone; w PoC tylko izolowany host | P |

## 5. Macierz nadrzędna (ARCH.4)

Wiersz oznacza inicjatora nowego połączenia, kolumna odbiorcę. T = dozwolona wyłącznie komunikacja wskazana w szczegółowych regułach; N = zakaz bezpośredniej komunikacji; X = wewnątrz strefy. Odpowiedzi na zatwierdzone połączenia dopuszcza conntrack. T nie oznacza dowolnych portów.

| Źródło / cel | REMOTE | CLOUD | BRANCH | YELLOW | BLUE | GREEN | RED |
|---|---|---|---|---|---|---|---|
| REMOTE | X | N | N | T | N* | N* | N |
| CLOUD | N | X | N | T | N | N | N |
| BRANCH | N | N | X | T | N | N | N |
| YELLOW | T | T | T | X | T | N | N |
| BLUE | N* | N | N | T | X | T | N |
| GREEN | N* | N | N | N | T | X | T* |
| RED | N | N | N | N | N | N* | X |

Rozstrzygnięcia wszystkich sześciu pól `?` z instrukcji:

- REMOTE → BLUE i BLUE → REMOTE: N; dostęp przez PROXY w DMZ, bez bezpośredniej sesji.
- REMOTE → GREEN i GREEN → REMOTE: N; pośrednictwo PROXY i WEB ogranicza ekspozycję backendu.
- GREEN → RED: T wyłącznie APP-01 → DB-01 TCP/5432; stacje użytkowników nie mają dostępu do bazy.
- RED → GREEN: N dla nowych połączeń; odpowiedzi DB w zatwierdzonej sesji są dozwolone.

Dla wymaganych relacji TAK pomiędzy YELLOW i zdalnymi lokalizacjami wdrożono HTTPS do PROXY oraz osobny demonstracyjny endpoint /health HTTPS/8443 w kierunku odwrotnym. Uzasadnienie biznesowe pozostaje założeniem projektu. BLUE–YELLOW: F05 i F10; BLUE–GREEN: F06–F09. Żaden firewall nie jest traktowany jako pośrednik aplikacyjny: zwykły routing nie realizuje zakazu bezpośredniej komunikacji.

### 5.1 Dodatkowe strefy

| Inicjator | Cel | Dopuszczone nowe połączenia |
|---|---|---|
| WAN | YELLOW / FW-EDGE | F01, F02 |
| MGMT | MGMT | ADMIN → JUMP TCP/22 (F12) |
| MGMT | YELLOW, BLUE, GREEN, RED, SOC, firewalle | JUMP → jawnie wskazane cele TCP/22 (F13), SIEM TCP/443 (F14) |
| MGMT | FW-BRANCH, FW-CLOUD | JUMP → adres LAN firewalla TCP/22, R |
| YELLOW, BLUE | SOC | F15–F16, TCP/6514 |
| GREEN | SOC | F17 TCP/1514,1515 |
| SOC | SOC | HIDS/NIDS → SIEM TCP/6514 |
| SOC | BLUE, GREEN | F18, profil skanowania P |
| FW-INTERNAL | SOC | F15 TCP/6514 |
| Wszystkie pozostałe | Wszystkie | DROP nowych połączeń; kontrola hostowa dla tego samego VLAN |

## 6. Szczegółowa macierz FW-EDGE

Wszystkie poniższe reguły R znajdują się w `network/firewall/edge/nftables.conf`. Port jest docelowy, chyba że wskazano sport. Wiersze grupujące hosty oznaczają osobne dopuszczenia dla każdego wymienionego hosta.

| ID | Łańcuch | Wejście → wyjście | Źródło → cel | Protokół/port | Akcja / stan |
|---|---|---|---|---|---|
| F01a | INPUT | wan0 → lokalny | 192.0.2.20 → 192.0.2.10 | UDP/51820 | ALLOW R |
| F01b | INPUT | wan0 → lokalny | 192.0.2.30 → 192.0.2.10 | UDP/51821 | ALLOW R |
| F01c | INPUT | wan0 → lokalny | WAN → 192.0.2.10 | UDP/51822 | ALLOW R |
| F02 | PREROUTING + FORWARD | wan0 → dmz0 | WAN → 192.0.2.10 → PROXY-01 | TCP/443 | DNAT + ALLOW R, wymagany ct status dnat |
| F03a | FORWARD | wg-branch → dmz0 | BRANCH-01 → PROXY-01 | TCP/443 | ALLOW R |
| F03b | FORWARD | wg-cloud → dmz0 | CLOUD-01 → PROXY-01 | TCP/443 | ALLOW R |
| F03c | FORWARD | wg-remote → dmz0 | REMOTE-01 → PROXY-01 | TCP/443 | ALLOW R |
| F04a | FORWARD | dmz0 → wg-branch | PROXY-01 → BRANCH-01 | TCP/8443 | ALLOW R |
| F04b | FORWARD | dmz0 → wg-cloud | PROXY-01 → CLOUD-01 | TCP/8443 | ALLOW R |
| F04c | FORWARD | dmz0 → wg-remote | PROXY-01 → REMOTE-01 | TCP/8443 | ALLOW R |
| F13a | INPUT | dmz0 → lokalny | JUMP-01 → FW-EDGE | TCP/22 | ALLOW R |
| D01 | INPUT | dmz0 → lokalny | JUMP-01 → FW-EDGE | ICMP echo-request | ALLOW R |
| F13b | FORWARD | dmz0 → wg-branch | JUMP-01 → 10.20.10.1 | TCP/22 | ALLOW R |
| F13c | FORWARD | dmz0 → wg-cloud | JUMP-01 → 10.30.10.1 | TCP/22 | ALLOW R |
| F01d | OUTPUT | lokalny → wan0 | FW-EDGE → 192.0.2.20 | UDP sport 51820 | ALLOW R |
| F01e | OUTPUT | lokalny → wan0 | FW-EDGE → 192.0.2.30 | UDP sport 51821 | ALLOW R |
| F01f | OUTPUT | lokalny → wan0 | FW-EDGE → WAN | UDP sport 51822 | ALLOW R |
| F15 | OUTPUT | lokalny → dmz0 | 10.10.10.1 → SIEM-01 | TCP/6514 | ALLOW R |
| F99 | INPUT/FORWARD/OUTPUT | dowolny | pozostały ruch | dowolny | DROP R |

Nie ma SNAT ani domyślnej trasy do rzeczywistego Internetu. DNAT nie dopuszcza bezpośredniego połączenia WAN z adresem PROXY bez translacji. Zestawienie trzech tuneli potwierdzają testy integracji, nie sam nasłuch UDP.

## 7. Szczegółowa macierz FW-INTERNAL

| ID | Łańcuch | Wejście → wyjście | Źródło → cel | Protokół/port | Akcja / stan |
|---|---|---|---|---|---|
| F05 | FORWARD | dmz0 → lan0.20 | PROXY → WEB | TCP/443 | ALLOW R |
| F06 | FORWARD | lan0.20 → lan0.30 | WEB → APP | TCP/8443 | ALLOW R |
| F07 | FORWARD | lan0.30 → lan0.20 | PC-01, PC-02 → WEB | TCP/443 | ALLOW R |
| F08 | FORWARD | lan0.30 → lan0.20 | PC-01, PC-02 → SHARED | TCP/445 | ALLOW R |
| F09 | FORWARD | lan0.30 → lan0.20 | PC-01, PC-02, APP → DNS-02 | TCP/UDP 53 | ALLOW R |
| F10 | FORWARD | lan0.20 → dmz0 | DNS-02 → DNS-01 | TCP/UDP 53 | ALLOW R |
| F11 | FORWARD | lan0.30 → lan0.40 | APP → DB | TCP/5432 | ALLOW R |
| F13a | INPUT | lan0.50 → lokalny | JUMP → FW-INTERNAL | TCP/22 | ALLOW R |
| D02 | INPUT | lan0.50 → lokalny | JUMP → FW-INTERNAL | ICMP echo-request | ALLOW R |
| F13b | FORWARD | lan0.50 → według trasy | JUMP → zbiór managed_hosts | TCP/22 | ALLOW R; reguła nie ogranicza oifname |
| F13c (część F13b) | FORWARD | lan0.50 → dmz0 | JUMP → 10.20.10.1, 10.30.10.1 (w managed_hosts) | TCP/22 | ALLOW R |
| D01 | FORWARD | lan0.50 → dmz0 | JUMP → 10.10.10.1 | ICMP echo-request | ALLOW R |
| F14 | FORWARD | lan0.50 → lan0.60 | JUMP → SIEM | TCP/443 | ALLOW R |
| F15a | FORWARD | dmz0 → lan0.60 | 10.10.10.1 → SIEM | TCP/6514 | ALLOW R |
| F15b | OUTPUT | lokalny → lan0.60 | 10.10.60.1 → SIEM | TCP/6514 | ALLOW R |
| F16a | FORWARD | dmz0 → lan0.60 | DNS-01 → SIEM | TCP/6514 | ALLOW R |
| F16b | FORWARD | lan0.20 → lan0.60 | WEB, SHARED, DNS-02 → SIEM | TCP/6514 | ALLOW R |
| F17 | FORWARD | lan0.30 → lan0.60 | PC-01, PC-02, APP → HIDS | TCP/1514,1515 | ALLOW R |
| F18 | FORWARD | lan0.60 → lan0.20/30 | SCAN → BLUE/GREEN | TCP/UDP, profil do zatwierdzenia | P, obecnie DROP |
| F99 | INPUT/FORWARD/OUTPUT | dowolny | pozostały ruch | dowolny | DROP R |

`managed_hosts`: DNS-01, PROXY-01, WEB-01, SHARED-01, DNS-02, PC-01, PC-02, APP-01, DB-01, VAULT-01, SIEM-01, HIDS-01, NIDS-01, SCAN-01, FW-EDGE (10.10.10.1). Zawiera także 10.20.10.1 (FW-BRANCH) i 10.30.10.1 (FW-CLOUD); nie obejmuje ADMIN-01. Wyjście zależy od trasy do celu: dmz0 lub odpowiedni lan0.VID. Reguła F13b nie jest ograniczona do dmz0.

### 7.1 Reguły wspólne i odmowy

| Warunek | Łańcuch | Akcja |
|---|---|---|
| Loopback | INPUT/OUTPUT | ACCEPT |
| Nieprawidłowy stan conntrack | INPUT/FORWARD/OUTPUT | DROP |
| ESTABLISHED, RELATED | INPUT/FORWARD/OUTPUT | ACCEPT z licznikiem |
| ICMP destination-unreachable, time-exceeded, parameter-problem | OUTPUT | ACCEPT |
| Nowe połączenie bez jawnego zezwolenia | INPUT/FORWARD/OUTPUT | DROP z ograniczonym logowaniem |

Antispoof działa przed akceptacją stanową w INPUT i FORWARD. EDGE odrzuca z WAN źródła 10/8, 172.16/12, 192.168/16 i 127/8; na wg-branch dopuszcza źródła 10.20.10.0/24 i 10.255.1.2, na wg-cloud 10.30.10.0/24 i 10.255.2.2, na wg-remote wyłącznie 10.40.10.10; z dmz0 odrzuca źródła z trzech zdalnych podsieci. INTERNAL wymaga źródła zgodnego z podsiecią każdego lan0.VID i odrzuca na dmz0 źródła z lokalnych VLAN 20–60. Jest to walidacja podsieci, nie ochrona przed podszyciem się pod inny host w tym samym VLAN.

Logowanie nowych dopuszczeń i odmów wykorzystuje NFLOG: grupa 10 dla EDGE, 20 dla INTERNAL; prefiksy `BEKOM FW-EDGE ALLOW/DROP` i `BEKOM FW-INTERNAL ALLOW/DROP`. Odmowy mają limit logowania 20/s, burst 40; licznik obejmuje również nielogowane odmowy. Odpowiedzi stanowe nie są osobno logowane. Transport do SIEM TCP/6514 przez ulogd i rsyslog mTLS oraz korelację Wazuh potwierdzają testy BEKOM-26–29.

## 8. Macierze pozostałych punktów egzekwowania

| Punkt | Źródło → cel / kierunek | Protokół/port | Akcja |
|---|---|---|---|
| FW-BRANCH | WAN 192.0.2.10 ↔ 192.0.2.20 | UDP WireGuard; 51820 po obu stronach | ALLOW |
| FW-CLOUD | WAN 192.0.2.10 ↔ 192.0.2.30 | UDP WireGuard; 51821 po obu stronach | ALLOW |
| FW-BRANCH | LAN BRANCH-01 → wg0 → PROXY | TCP/443 | ALLOW |
| FW-CLOUD | LAN CLOUD-01 → wg0 → PROXY | TCP/443 | ALLOW |
| FW-BRANCH | wg0 PROXY → LAN BRANCH-01 | TCP/8443 | ALLOW |
| FW-CLOUD | wg0 PROXY → LAN CLOUD-01 | TCP/8443 | ALLOW |
| FW-BRANCH | wg0 JUMP → lokalny 10.20.10.1 | TCP/22 | ALLOW |
| FW-CLOUD | wg0 JUMP → lokalny 10.30.10.1 | TCP/22 | ALLOW |
| REMOTE-01 | WAN → EDGE | UDP/51822 | ALLOW |
| REMOTE-01 | wg0 → PROXY | TCP/443 | ALLOW |
| REMOTE-01 | wg0 PROXY → lokalny | TCP/8443 | ALLOW |
| Wszystkie zdalne firewalle | Odpowiedzi stanowe | ESTABLISHED/RELATED | ALLOW |
| Wszystkie zdalne firewalle | Pozostałe nowe połączenia | dowolny | DROP |
| PROXY | WAN/VPN → HTTPS frontend | TCP/443 | ALLOW tylko publiczne zasoby; prywatne zasoby po autoryzacji VPN i aplikacji |
| PROXY | → WEB | TCP/443 | ALLOW; inne backendy DROP |
| WEB | → APP | TCP/8443 | ALLOW; inne backendy DROP |
| APP | → DB | TCP/5432 | ALLOW; konto aplikacji z minimalnymi uprawnieniami |
| JUMP host | ADMIN → JUMP | TCP/22 | ALLOW; pozostałe źródła DROP |
| JUMP host | → zarządzane hosty | TCP/22, SIEM TCP/443 | ALLOW zgodnie z F13–14 |
| Hosty zarządzane | JUMP → port administracyjny | TCP/22 | ALLOW; pozostałe źródła DROP |
| SIEM host | HIDS, NIDS → SIEM w VLAN60 | TCP/6514 | ALLOW |
| SIEM host | F15/F16 → kolektor, JUMP → dashboard | TCP/6514,443 odpowiednio | ALLOW; inne źródła DROP |
| HIDS host | GREEN → HIDS | TCP/1514,1515 | ALLOW; inne źródła DROP |
| DNS-02 | GREEN → DNS-02 | TCP/UDP 53 | ALLOW |
| DNS-01 | DNS-02 → DNS-01 | TCP/UDP 53 | ALLOW |
| DNS-01 | → zewnętrzny resolver | TCP/UDP 53 | P, zewnętrzny resolver nie jest częścią izolowanego PoC |
| SCAN | → BLUE/GREEN | zatwierdzony profil TCP/UDP | P; do czasu zatwierdzenia DROP |
| Hosty i pośrednicy | Pozostałe nowe połączenia nieujęte w zatwierdzonym profilu usług | dowolny | DROP, z uwzględnieniem odpowiedzi stanowych |

WireGuard AllowedIPs po stronie EDGE: BRANCH 10.20.10.0/24 i 10.255.1.2/32; CLOUD 10.30.10.0/24 i 10.255.2.2/32; REMOTE 10.40.10.10/32. Po stronie S2S zdalne trasy obejmują 10.10.10.0/24 i 10.10.50.0/24 (plus bezpośrednio podłączona podsieć tunelu); REMOTE ma jedynie 10.10.10.20/32 i 10.40.10.1/32 przez wg0. Dodatkowe ograniczenia wymuszają filtry portów. AllowedIPs nie zastępuje filtracji portów. Szczegółowe profile hostów opisano w ARCH.6; powyższa macierz streszcza politykę, a źródłem wykonawczym pozostają pliki konfiguracji. F18 jest nadal projektowane.

## 9. Separacja i adresacja (ARCH.5)

| Segment | VLAN | Podsieć | Brama | Przełącznik |
|---|---|---|---|---|
| WAN | brak tagu | 192.0.2.0/24 | brak | br-wan |
| YELLOW | 10 | 10.10.10.0/24 | 10.10.10.1 | br-dmz |
| BLUE | 20 | 10.10.20.0/24 | 10.10.20.1 | br-core |
| GREEN | 30 | 10.10.30.0/24 | 10.10.30.1 | br-core |
| RED | 40 | 10.10.40.0/24 | 10.10.40.1 | br-core |
| MGMT | 50 | 10.10.50.0/24 | 10.10.50.1 | br-core |
| SOC | 60 | 10.10.60.0/24 | 10.10.60.1 | br-core |
| BRANCH | 110 | 10.20.10.0/24 | 10.20.10.1 | br-branch |
| CLOUD | 210 | 10.30.10.0/24 | 10.30.10.1 | br-cloud |
| REMOTE | tunel L3 | 10.40.10.0/24 | peer 10.40.10.1 | WireGuard |
| VPN-BRANCH | tunel L3 | 10.255.1.0/30 | peer | WireGuard |
| VPN-CLOUD | tunel L3 | 10.255.2.0/30 | peer | WireGuard |

### 9.1 Hosty

| Host | Adres IPv4 | Funkcja |
|---|---|---|
| DNS-01 | 10.10.10.10 | główny DNS |
| PROXY-01 | 10.10.10.20 | reverse proxy |
| WEB-01 | 10.10.20.10 | frontend WWW |
| SHARED-01 | 10.10.20.20 | SMB |
| DNS-02 | 10.10.20.53 | DNS przekazujący |
| PC-01 | 10.10.30.10 | stanowisko |
| PC-02 | 10.10.30.11 | stanowisko |
| APP-01 | 10.10.30.20 | backend |
| DB-01 | 10.10.40.10 | PostgreSQL |
| VAULT-01 | 10.10.40.20 | zasób krytyczny |
| JUMP-01 | 10.10.50.10 | serwer pośredniczący |
| ADMIN-01 | 10.10.50.20 | stanowisko administratora |
| SIEM-01 | 10.10.60.10 | kolektor i SIEM |
| HIDS-01 | 10.10.60.20 | serwer HIDS |
| NIDS-01 | 10.10.60.30 | sensor NIDS |
| SCAN-01 | 10.10.60.40 | skaner podatności |
| BRANCH-01 | 10.20.10.10 | host drugiego biura |
| CLOUD-01 | 10.30.10.10 | host chmury |
| REMOTE-01 | 192.0.2.40/24; 10.40.10.10/32 | WAN eth0 i wg0 |

Wszystkie pozostałe hosty mają eth0 z prefiksem /24 i bramą zgodną z tabelą segmentów.

### 9.2 Interfejsy urządzeń

| Urządzenie | Interfejs | Adres |
|---|---|---|
| FW-EDGE | wan0 | 192.0.2.10/24 |
| FW-EDGE | dmz0 | 10.10.10.1/24 |
| FW-INTERNAL | dmz0 | 10.10.10.254/24 |
| FW-INTERNAL | lan0 | brak adresu |
| FW-INTERNAL | lan0.20/30/40/50/60 | 10.10.VID.1/24 |
| FW-EDGE | wg-branch | 10.255.1.1/30 |
| FW-EDGE | wg-cloud | 10.255.2.1/30 |
| FW-EDGE | wg-remote | 10.40.10.1/24 |
| FW-BRANCH | wan0 / lan0 / wg0 | 192.0.2.20/24; 10.20.10.1/24; 10.255.1.2/30 |
| FW-CLOUD | wan0 / lan0 / wg0 | 192.0.2.30/24; 10.30.10.1/24; 10.255.2.2/30 |

Źródło adresacji: `docs/addressing.csv`. WAN wykorzystuje dokumentacyjną podsieć TEST-NET-1; nie jest rzeczywistym Internetem.

### 9.3 Porty przełączników

| Bridge | Porty | Tryb |
|---|---|---|
| br-wan | FW-EDGE, FW-BRANCH, FW-CLOUD, REMOTE-01 | nietagowany, VLAN filtering=0 |
| br-branch | FW-BRANCH LAN, BRANCH-01 | access 110 |
| br-cloud | FW-CLOUD LAN, CLOUD-01 | access 210 |
| br-dmz | v-edge-dmz, v-int-dmz, v-dns01, v-proxy01 | access 10, PVID 10, Egress Untagged |
| br-core | v-int-core | trunk 20,30,40,50,60; bez native VLAN |
| br-core | v-web01, v-shared01, v-dns02 | access 20 |
| br-core | v-pc01, v-pc02, v-app01 | access 30 |
| br-core | v-db01, v-vault01 | access 40 |
| br-core | v-jump01, v-admin01 | access 50 |
| br-core | v-siem01, v-hids01, v-nids01, v-scan01 | access 60 |

br-dmz i br-core mają VLAN filtering=1, domyślny PVID=0. Każdy port access ma jawny PVID i nietagowane wyjście. Trunk nie ma adresu IP na interfejsie nadrzędnym; subinterfejsy VLAN terminują ruch L3. Bridge nie posiada adresacji hosta. W PoC oprócz lokalnych portów istnieją porty zdalne i dedykowane ścieżki kopii ruchu NIDS (mon0/mon1); nie są domenami routingu. Linux Bridge może przyjąć ramkę już otagowaną właściwym VID na porcie access; nie jest to gwarancja odrzucania wszystkich tagów wejściowych.

```mermaid
flowchart LR
 A[PC-01 eth0] <-->|veth| B[v-pc01 access 30]
 B --- C[br-core]
 C --- D[v-int-core trunk]
 D <-->|veth| E[FW-INTERNAL lan0]
 E --- F[lan0.30]
 F --- G[nftables / routing]
 G --- H[lan0.40]
```

## 10. Routing i przykłady przepływów

FW-EDGE ma trasy do 10.10.20.0/24–10.10.60.0/24 przez 10.10.10.254 dev dmz0. FW-INTERNAL ma sieci lokalne bezpośrednio podłączone i default via 10.10.10.1 dev dmz0. DNS-01 i PROXY-01 mają default via 10.10.10.1 oraz trasę 10.10.0.0/16 via 10.10.10.254; bardziej szczegółowa trasa podłączona /24 ma pierwszeństwo. FW-EDGE kieruje 10.20.10.0/24, 10.30.10.0/24 i 10.40.10.0/24 przez odpowiednie wg. Brak tras do zakazanych sieci po stronie zdalnej to celowa część segmentacji. IP forwarding jest uruchamiany po załadowaniu polityki nftables.

```mermaid
sequenceDiagram
 participant R as REMOTE
 participant E as FW-EDGE
 participant P as PROXY
 participant I as FW-INTERNAL
 participant W as WEB
 participant A as APP
 participant D as DB
 R->>E: VPN + HTTPS
 E->>P: TCP 443 (F03)
 P->>I: Nowa sesja TCP 443
 I->>W: F05
 W->>I: Nowa sesja TCP 8443
 I->>A: F06
 A->>I: Nowa sesja TCP 5432
 I->>D: F11
 D-->>A: Odpowiedź przez INTERNAL
 A-->>W: Odpowiedź przez INTERNAL
 W-->>P: Odpowiedź przez INTERNAL
 P-->>R: Odpowiedź przez EDGE i VPN
```

Jest to przepływ wdrożony i testowany; każda sesja aplikacyjna jest osobnym połączeniem. PC-01 → DB-01 TCP/5432 trafia przez lan0.30 do FW-INTERNAL, nie pasuje do F11 i jest odrzucany. PC-01 → PC-02 pozostaje w VLAN30, nie trafia do łańcucha FORWARD. DNS klienta GREEN trafia do DNS-02, który inicjuje osobne zapytanie do DNS-01; nie ma bezpośredniego GREEN → YELLOW.

## 11. Powiązanie z usługami bezpieczeństwa wariantu A

| Wymaganie | Realizacja projektowa / PoC | Przepływ |
|---|---|---|
| A.SEC.1 | WireGuard S2S EDGE–BRANCH/CLOUD | F01, F03, F04 |
| A.SEC.2 | WireGuard remote access, pojedynczy peer zamiast routowania całego LAN | F01, F03, F04 |
| A.SEC.3/3.1 | Suricata NIDS, kopie ruchu YELLOW i BLUE, osobne interfejsy bez IP, alerty do SIEM | F16, mirroring R |
| A.SEC.4/4.1/4.2 | Agenci GREEN, dedykowany HIDS, alerty do SIEM | F17, F16 |
| A.SEC.5 | Dedykowany skaner w SOC | F18 P |
| A.SEC.6 | Logi hostów BLUE | F16 |
| A.SEC.7 | NFLOG → ulogd2 → rsyslog → SIEM | F15 |
| A.SEC.8/8.1 | DNS-01 YELLOW, DNS-02 BLUE | F09, F10 |
| A.SEC.9 | Logi DNS do SIEM | F16 |
| A.SEC.10 | Kolektor i SIEM z wyszukiwaniem i korelacją | F14–F16 |
| A.SEC.11 | MGMT, JUMP, SSH, ograniczenia hostowe | F12–F14 |

## 12. Decyzje projektowe (wkład do ARCH.10)

| Decyzja | Alternatywa | Uzasadnienie i kompromis |
|---|---|---|
| Dwa lokalne firewalle | Jeden firewall wielointerfejsowy | Wyraźna granica DMZ i oddzielna kontrola wewnętrzna; większa złożoność routingu |
| VLAN i Linux Bridge | Zwykłe sieci Docker | Jawna demonstracja 802.1Q, access/trunk i izolacji; konieczne skrypty veth |
| Docker Compose | VM/GNS3 | Odtwarzalność i mniejsze zużycie zasobów; współdzielone jądro, słabsza izolacja niż VM |
| WireGuard | IPsec, ZTNA | Prosta konfiguracja tuneli L3; konieczne niezależne reguły portów i autoryzacja aplikacyjna |
| Reverse proxy | Bezpośrednie publikowanie WEB/APP | Ograniczenie bezpośredniej ekspozycji i osobne sesje |
| DNS przekazujący w BLUE | Bezpośredni DNS z GREEN do YELLOW | Zgodność z zakazem bezpośredniego przepływu |
| MGMT i SOC osobno | Wspólna strefa administracji i monitoringu | Ograniczenie skutków przejęcia usług monitoringu |
| NFLOG | Bezpośredni kernel log | Przechwytywanie zdarzeń w namespace; potrzebny dodatkowy transport |
| Brak SNAT i rzeczywistego Internetu | NAT do sieci hosta | Zachowanie adresów źródłowych i izolacja laboratorium |

## 13. Weryfikacja (wkład do ARCH.11)

| Przepływ | Test pozytywny | Test negatywny | Dowód |
|---|---|---|---|
| F01 | handshake każdego peera | nieuprawniony peer/port | wg show, NFLOG |
| F02 | WAN → EDGE:443 | WAN → PROXY bez DNAT lub EDGE:80 | PCAP, liczniki NAT |
| F03 | każdy zdalny host → PROXY:443 | zdalny host → WEB:443 | NFLOG, wynik klienta |
| F04 | PROXY → każdy zdalny host:8443 | PROXY → zdalny host:22 | NFLOG |
| F05 | PROXY → WEB:443 | PROXY → APP:8443 | NFLOG |
| F06 | WEB → APP:8443 | WEB → DB:5432 | NFLOG |
| F07 | każdy PC → WEB:443 | PC → WEB:22 | NFLOG |
| F08 | każdy PC → SHARED:445 | PC → SHARED:22 | NFLOG |
| F09 | każdy GREEN → DNS-02 UDP i TCP 53 | GREEN → DNS-01:53 | NFLOG |
| F10 | DNS-02 → DNS-01 UDP i TCP 53 | WEB → DNS-01:53 | NFLOG |
| F11 | APP → DB:5432 | PC → DB:5432 | NFLOG |
| F12 | ADMIN → JUMP:22 | PC → JUMP:22 | log SSH, NFLOG |
| F13 | JUMP → każdy zatwierdzony host:22 | PC → zarządzany host:22 | log SSH, NFLOG |
| F14 | JUMP → SIEM:443 | PC → SIEM:443 | NFLOG, log usługi |
| F15 | oba FW → SIEM:6514 | PC → SIEM:6514 | kolektor, NFLOG |
| F16 | każdy wskazany nadawca → SIEM:6514 | niezatwierdzony host → SIEM:6514 | kolektor, firewall hostowy |
| F17 | każdy GREEN → HIDS:1514 i 1515 | BLUE → HIDS:1514 | NFLOG, log HIDS |
| F18 | SCAN → zatwierdzony port BLUE/GREEN po integracji | SCAN → RED | NFLOG, raport skanera |
| F99 | kontrolny dozwolony F07 | nieujęty port 9999 między strefami | NFLOG, licznik DROP |
| D01/D02 | JUMP → firewall ICMP echo | PC → firewall ICMP echo | NFLOG |

Testy odmowy powinny potwierdzać nasłuch celu, aby odróżnić blokadę od braku usługi. Dla każdej grupy należy powtórzyć test dla każdego hosta i protokołu; plan ARCH.11 obejmuje również reguły zdalne i hostowe. Wynik końcowy: 85 PASS, 0 FAIL, 0 SKIP, 1 PLANNED (F18). Wybrane zakazy VPN zostały potwierdzone brakiem trasy (NO_ROUTE), nie logiem DROP; port 9999 sprawdzono z tymczasowym nasłuchem. Szczegóły: [odbiór końcowy](../final-acceptance.md). Wiersz F99 jest regułą odmowy, dlatego kontrola pozytywna dotyczy wyjątku, nie samej odmowy.

| Dotychczasowa weryfikacja | Wynik | Materiał |
|---|---|---|
| VLAN | 14/14 | `evidence/bekom-01/` |
| Routing | 64/64 | `evidence/bekom-02/` |
| Firewalle, syntetyczne usługi | 106/106 | `evidence/bekom-03/` |
| Healthcheck lokalny | 123/123 | `evidence/bekom-04/` |
| Restart i rollback po błędzie hooka | PASS | `evidence/bekom-04/` |

307 zaliczonych kontroli nie oznacza 307 niezależnych scenariuszy bezpieczeństwa ani kompletnej walidacji usług docelowych.

## 14. Ograniczenia i decyzje końcowe

- F18: skaner jest elementem architektury, a nie działającą usługą; profil wymaga zatwierdzenia przed otwarciem. SCAN pozostaje odizolowany.
- VAULT: host zarządzany przez SSH, bez usługi przechowywania sekretów.
- DNS-01 obsługuje lokalną domenę; brak dostępu do rzeczywistego Internetu.
- SIEM: lekki panel odczytu, bez pełnego indeksowania; rzeczywiste logi usług BLUE i DNS oraz wpisy SSH, bez gwarancji zbierania wszystkich logów systemowych.
- NIDS działa pasywnie; nie zastępuje firewalli, a szyfrowanie ogranicza wgląd w treść TLS.
- Ochrona L2: filtry hostowe i walidacja podsieci nie zastępują pełnej ochrony przed podszyciem się pod adres innego hosta w tym samym VLAN.
- PoC współdzieli jądro Linux w VM; nie jest instalacją produkcyjną. Aktualizacje, trwała retencja, HA i zarządzanie sekretami wymagają osobnego projektu.

## 15. Dokumentacja powiązana

- [Adresacja](../addressing.csv)
- [Przepływy](../flows.csv)
- [Routing](routing.md)
- [Firewalle](firewall.md)
- [Orkiestracja](orchestration.md)
- [Konfiguracja EDGE](../../network/firewall/edge/nftables.conf)
- [Konfiguracja INTERNAL](../../network/firewall/internal/nftables.conf)

Podstawa wymagań: BEKOM26Z-Proj-Lab-2.pdf, rozdział ARCH.1–ARCH.11 i wariant A. Podstawa stanu konfiguracji: wymienione pliki CSV i nftables oraz wyniki testów modułów oraz końcowa macierz i regresje BEKOM-29.
