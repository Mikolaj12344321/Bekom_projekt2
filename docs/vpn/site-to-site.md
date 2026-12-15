# WireGuard site-to-site – A.SEC.1 (BEKOM-07)

Właściciel: moduł B (VPN). Implementacja: `vpn/scripts/s2s-up.sh`,
`vpn/tunnels.csv`, `vpn/firewall/{branch,cloud}/nftables.conf`.
Testy: `vpn/tests/test-s2s.sh`, dowody: `evidence/bekom-07/`.

## 1. Cel

Połączenie dwóch lokalizacji zdalnych – Biura 2 (VLAN 110) i Chmury
(VLAN 210) – z siedzibą przez niezaufany WAN. Lokalizacje mają dostęp
wyłącznie do usług strefy żółtej (PROXY-01), a administracja ich
firewallami odbywa się z JUMP-01 przez tunel, nigdy przez WAN.
Lokalizacje nie komunikują się ze sobą.

## 2. Diagram

```mermaid
flowchart LR
  subgraph B2[Biuro 2 - VLAN 110, 10.20.10.0/24]
    B[BRANCH-01<br/>10.20.10.10]
    FB[FW-BRANCH<br/>lan0 10.20.10.1<br/>wg0 10.255.1.2/30]
  end
  subgraph CL[Chmura - VLAN 210, 10.30.10.0/24]
    C[CLOUD-01<br/>10.30.10.10]
    FC[FW-CLOUD<br/>lan0 10.30.10.1<br/>wg0 10.255.2.2/30]
  end
  subgraph WAN[WAN 192.0.2.0/24 - niezaufany]
    W((WAN))
  end
  subgraph HQ[Siedziba]
    E[FW-EDGE<br/>wan0 192.0.2.10<br/>wg-branch 10.255.1.1/30<br/>wg-cloud 10.255.2.1/30]
    P[PROXY-01 10.10.10.20<br/>strefa żółta]
    J[JUMP-01 10.10.50.10<br/>MGMT]
  end

  B --- FB
  C --- FC
  FB == "UDP 51820<br/>192.0.2.20" ==> W
  FC == "UDP 51821<br/>192.0.2.30" ==> W
  W ==> E
  E -- "F03 TCP 443 / F04 TCP 8443" --- P
  J -. "F13 TCP 22 do 10.20.10.1 / 10.30.10.1" .-> E
  FB -. "brak tunelu spoke-to-spoke (DROP)" .- FC
```

Topologia hub-and-spoke: FW-EDGE jest jedynym koncentratorem. Między
FW-BRANCH a FW-CLOUD nie ma tunelu ani reguł; ruch między lokalizacjami
nie ma też trasy przez FW-EDGE (AllowedIPs peerów nie obejmują drugiej
lokalizacji).

## 3. Konfiguracja i porty

| Tunel | Koniec EDGE | Koniec zdalny | UDP | Endpoint WAN peera |
|---|---|---|---|---|
| branch | `wg-branch` 10.255.1.1/30 | FW-BRANCH `wg0` 10.255.1.2/30 | 51820 | 192.0.2.20 |
| cloud | `wg-cloud` 10.255.2.1/30 | FW-CLOUD `wg0` 10.255.2.2/30 | 51821 | 192.0.2.30 |

| Parametr | FW-EDGE | FW-BRANCH / FW-CLOUD |
|---|---|---|
| AllowedIPs | adres tunelowy peera /32 + LAN peera /24 | adres tunelowy EDGE /32, 10.10.10.0/24 (żółty), 10.10.50.0/24 (MGMT) |
| Trasy | LAN peera `dev wg-*` | 10.10.10.0/24 i 10.10.50.0/24 `dev wg0` |
| Endpoint | stały adres WAN peera | 192.0.2.10:<port tunelu> |
| PersistentKeepalive | – | 25 s |
| PresharedKey | osobny na tunel | ten sam PSK |
| NAT | brak | brak |

Przepływy przez tunele (`docs/flows.csv`):

| ID | Ruch | FW-EDGE | Firewall zdalny |
|---|---|---|---|
| F01 | WireGuard: firewall zdalny ↔ FW-EDGE, UDP 51820/51821 | input/output `wan0`, tylko adres WAN peera | input/output `wan0`, tylko 192.0.2.10 |
| F03 | BRANCH-01 / CLOUD-01 → PROXY-01 TCP 443 | forward `wg-*` → `dmz0` | forward `lan0` → `wg0` |
| F04 | PROXY-01 → BRANCH-01 / CLOUD-01 TCP 8443 | forward `dmz0` → `wg-*` | forward `wg0` → `lan0` |
| F13 | JUMP-01 → 10.20.10.1 / 10.30.10.1 TCP 22 | forward `dmz0` → `wg-*` | input `wg0` |
| F99 | wszystko inne | drop + log | drop + log |

## 4. Wymagania hardeningu

| Wymaganie | Realizacja |
|---|---|
| Domyślna blokada | input, forward, output `policy drop` na FW-BRANCH/FW-CLOUD (jak FW-EDGE) |
| Antyspoofing | `wan0`: odrzucenie adresów prywatnych i loopback; `lan0`: tylko podsieć lokalizacji; `wg0`: tylko EDGE, żółty, MGMT i nigdy adresy własnej lokalizacji |
| Kryptograficzne wiązanie adresów | AllowedIPs – pakiet z tunelu jest przyjmowany tylko, gdy adres źródłowy należy do zakresu przypisanego kluczowi peera |
| Brak zarządzania z WAN | SSH do firewalli zdalnych tylko na adresie LAN, tylko z JUMP-01, tylko przez tunel (F13) |
| Brak spoke-to-spoke | brak tunelu i tras między lokalizacjami; test T08 |
| Brak wyjścia do Internetu z lokalizacji | brak NAT i trasy domyślnej; forward `lan0` → `wan0` blokowany (test S08) |
| Ograniczenie ICMP | z WAN blokowane; z LAN tylko echo do własnej bramy (diagnostyka) |
| Hosty nie routują | `net.ipv4.ip_forward=0` jawnie w compose (test S04) |
| Logowanie | prefiksy `BEKOM FW-BRANCH/FW-CLOUD ALLOW/DROP`, NFLOG grupy 30/40, limit częstości dla drop |

## 5. Zarządzanie kluczami

| Etap | Procedura |
|---|---|
| Generowanie | przy pierwszym `vpn/scripts/up.sh`: `wg genkey` / `wg genpsk` w kontenerze FW-EDGE – host nie wymaga narzędzi WireGuard |
| Separacja | osobna para kluczy dla każdego końca każdego tunelu (FW-EDGE ma inny klucz na `wg-branch` i `wg-cloud`) + osobny PSK na tunel; test T04 – 4 różne klucze publiczne |
| Przechowywanie | `vpn/keys/` na hoście laboratorium, katalog 700, pliki 600, wykluczony w `.gitignore` |
| Przekazanie | `wg setconf` przez stdin – klucz prywatny trafia do jądra, nie do systemu plików kontenera |
| Rotacja | usunięcie plików tunelu w `vpn/keys/`, ponowne `vpn/scripts/up.sh`; w produkcji okresowo i po zmianie administratora |
| Odebranie | `wg set wg-<tunel> peer <klucz> remove` na FW-EDGE – natychmiast przy kompromitacji lokalizacji |

PSK dodaje do uzgadniania kluczy warstwę symetryczną – mitygację
przyszłych ataków kwantowych na wymianę kluczy Curve25519.

## 6. Rola i model operacyjny

| Rola | Opis |
|---|---|
| Prewencja | szyfrowanie i uwierzytelnienie ruchu w WAN; allowlista F03/F04/F13; brak spoke-to-spoke; antyspoofing |
| Detekcja | logi drop firewalli (próby dostępu z lokalizacji poza PROXY-01, spoofing na `wg0`) → SIEM (A.SEC.7); brak handshake > 3 min w `wg show` |
| Reakcja | odcięcie lokalizacji przez usunięcie peera na FW-EDGE lub `ip link set wg-<tunel> down`; rotacja kluczy po incydencie |

| Kto | Kiedy | Jak |
|---|---|---|
| Administrator sieci (moduł B) | wdrożenie nowej lokalizacji | dopisanie wiersza w `vpn/tunnels.csv`, reguły na FW-EDGE i firewallu zdalnym, testy |
| Administrator sieci | okresowo | rotacja kluczy, przegląd reguł i liczników |
| SOC | alert: drop z `wg-*`, utrata tunelu | weryfikacja, eskalacja do administratora sieci |
| Administrator sieci | incydent w lokalizacji | odcięcie tunelu, analiza logów, nowe klucze przed przywróceniem |

## 7. Uzasadnienie decyzji

| Decyzja | Uzasadnienie | Alternatywa odrzucona |
|---|---|---|
| WireGuard | prosty model kryptograficzny, mała konfiguracja, moduł jądra, ta sama technologia dla site-to-site i remote access | IPsec/strongSwan – większa złożoność konfiguracji i diagnostyki w labie |
| Hub-and-spoke na FW-EDGE | jeden punkt egzekwowania polityki i logowania; zgodne z macierzą (Biuro 2 ↔ Chmura: N) | full mesh – niepotrzebne połączenia między lokalizacjami |
| Osobne interfejsy na tunel | osobne klucze, AllowedIPs, reguły i liczniki per lokalizacja; odcięcie jednej nie wpływa na drugą | jeden interfejs z wieloma peerami – wspólny klucz EDGE i wspólne reguły |
| Bez NAT | adresy źródłowe zachowane w logach (rozliczalność), proste reguły | NAT na peerach – utrata informacji o hoście źródłowym |
| Split: tylko żółty i MGMT | najmniejsze uprawnienia; reszta stref niewidoczna nawet na poziomie tras | dostęp do całej 10.10.0.0/16 |

## 8. Testy i wyniki

`vpn/tests/test-s2s.sh` – T01–T08: adresy, handshake, AllowedIPs i trasy,
klucze, F03/F04 przez oba tunele, PCAP (w WAN wyłącznie UDP 51820, TCP 443
widoczny tylko wewnątrz `wg0`), blokady do stref niebieskiej, czerwonej
i MGMT z testem kontrolnym, brak spoke-to-spoke. Wynik: 38/38 PASS
(`evidence/bekom-07/test-results.txt`). Regresja lokalizacji i WAN
(`test-sites.sh`, BEKOM-06): 51/51 PASS.
