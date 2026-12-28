# Remote Access VPN – A.SEC.2 (BEKOM-08)

Właściciel: moduł B (VPN). Implementacja: `vpn/scripts/ra-up.sh`,
`vpn/remote/`, testy `vpn/tests/test-ra.sh`, dowody `evidence/bekom-08/`.

## 1. Cel

Pracownik zdalny (REMOTE-01) łączy się z niezaufanej sieci (symulowany
Internet, WAN 192.0.2.0/24) i uzyskuje dostęp **wyłącznie** do aplikacji
firmowej publikowanej przez PROXY-01 (HTTPS 443). Pozostałe strefy są
niedostępne. Dostęp opiera się na indywidualnym kluczu urządzenia; dostęp
do danych wymaga dodatkowo uwierzytelnienia w aplikacji (`/app` na
PROXY-01, kontrakt §5).

## 2. Diagram

```mermaid
flowchart LR
  subgraph WAN[WAN 192.0.2.0/24 - niezaufany]
    R[REMOTE-01<br/>eth0 192.0.2.40<br/>wg0 10.40.10.10/32<br/>firewall hosta]
  end
  subgraph EDGE[FW-EDGE]
    W[wg-remote 10.40.10.1/24<br/>UDP 51822]
    F[nftables forward<br/>F03 / F04]
  end
  subgraph Y[Strefa żółta VLAN 10]
    P[PROXY-01 10.10.10.20<br/>HTTPS 443 /app + uwierzytelnienie]
  end
  X[Niebieski / zielony / czerwony / MGMT / SOC / Biuro 2 / Chmura]

  R == "WireGuard UDP 51822" ==> W
  W --> F
  F -- "F03 TCP 443" --> P
  P -- "F04 TCP 8443" --> F
  F -. "DROP" .-> X
```

## 3. Konfiguracja

| Parametr | FW-EDGE (`wg-remote`) | REMOTE-01 (`wg0`) |
|---|---|---|
| Adres | 10.40.10.1/24 | 10.40.10.10/32 |
| Port | UDP 51822 (stały) | losowy port źródłowy |
| Endpoint | brak – klient roamingowy | 192.0.2.10:51822 |
| AllowedIPs | 10.40.10.10/32 | 10.40.10.1/32, 10.10.10.20/32 |
| PersistentKeepalive | – | 25 s (utrzymanie stanu NAT po stronie użytkownika) |
| PresharedKey | osobny dla użytkownika | ten sam PSK |
| Trasy | 10.40.10.0/24 (connected) | 10.40.10.1/32, 10.10.10.20/32 dev wg0 |

**Split tunnel**: przez tunel trafiają tylko prefiksy firmowe z AllowedIPs;
ruch do Internetu idzie bezpośrednio. Brak trasy domyślnej przez `wg0`.

**Egzekwowanie po stronie firmy** (niezależne od konfiguracji klienta):

| Warstwa | Reguła |
|---|---|
| WireGuard (cryptokey routing) | EDGE przyjmuje z klucza użytkownika wyłącznie źródło 10.40.10.10/32 |
| nftables FW-EDGE, antyspoofing | `iifname "wg-remote" ip saddr != 10.40.10.10` → drop |
| nftables FW-EDGE, input | UDP 51822 z WAN (dowolne źródło – roaming) |
| nftables FW-EDGE, forward | F03: 10.40.10.10 → 10.10.10.20 TCP 443; F04: 10.10.10.20 → 10.40.10.10 TCP 8443; reszta → drop |
| PROXY-01 | `/app` tylko z autoryzowanych źródeł VPN i po uwierzytelnieniu (moduł D) |

**Firewall hosta REMOTE-01** (`vpn/remote/nftables.conf`): input `drop`,
przyjmowane tylko odpowiedzi, WireGuard od 192.0.2.10 i F04
(PROXY-01 → TCP 8443 przez `wg0`). Laptop w niezaufanej sieci nie wystawia
innych usług.

F04 (PROXY-01 → klient TCP 8443) to kanał wymagany w laboratorium dla
dwustronnego testu żółty → zdalny (kontrakt §7). W środowisku produkcyjnym
wymaga uzasadnienia biznesowego, np. zarządzanej usługi synchronizacji;
domyślnie byłby wyłączony.

## 4. Zarządzanie kluczami

| Etap | Procedura |
|---|---|
| Wydanie dostępu | Generowanie pary kluczy i PSK dla użytkownika (`wg genkey`, `wg genpsk`); dodanie peera na FW-EDGE z AllowedIPs = jeden adres /32 z puli 10.40.10.0/24; przekazanie konfiguracji klienta kanałem zaufanym. W PoC: `vpn/scripts/ra-up.sh`, klucze w `vpn/keys/` (700/600, poza git). |
| Indywidualność | Jeden użytkownik/urządzenie = jedna para kluczy + PSK + jeden adres. Brak kluczy współdzielonych; adres VPN identyfikuje użytkownika w logach FW-EDGE i SIEM. |
| Przechowywanie | Klucz prywatny klienta tylko na urządzeniu (w PoC: w jądrze, przekazany przez stdin, bez pliku w kontenerze). Klucz prywatny EDGE dla `wg-remote` różny od kluczy tuneli site-to-site. |
| Rotacja | Okresowo (np. co 90 dni) i po zmianie urządzenia: nowa para, podmiana peera na EDGE, usunięcie starej. W PoC: usunięcie `vpn/keys/remote.*` i ponowne `up.sh`. |
| Odebranie dostępu | Natychmiast przy odejściu pracownika, utracie urządzenia lub incydencie: `wg set wg-remote peer <klucz publiczny> remove` na FW-EDGE, usunięcie kluczy, zwolnienie adresu. Weryfikowane testem R09. |
| Utrata urządzenia | Jak odebranie dostępu + przegląd logów FW-EDGE/SIEM dla adresu użytkownika od ostatniego znanego czasu posiadania. |
| Skradziony klucz | Atakujący uzyskuje wyłącznie uprawnienia użytkownika: PROXY-01:443 i dalej uwierzytelnienie aplikacji. Zmiana AllowedIPs/tras po stronie klienta nie poszerza dostępu (test R07). |

Ograniczenie: WireGuard nie ma wbudowanego uwierzytelniania użytkownika
(hasło, MFA), wygasania kluczy ani centralnego katalogu. W tym projekcie
uzupełnia to uwierzytelnienie w aplikacji na PROXY-01; w produkcji –
zarządzanie konfiguracjami klientów (MDM) lub warstwa tożsamości (por. §5).

## 5. Porównanie: VPN WireGuard vs ZTNA

| Kryterium | Remote Access VPN (WireGuard) – wybrane | ZTNA (dostęp per aplikacja przez broker/proxy tożsamości) |
|---|---|---|
| Model dostępu | Sieciowy: klient dostaje adres w sieci firmowej, dostęp ograniczany regułami firewalla | Aplikacyjny: użytkownik widzi tylko opublikowane aplikacje, sieć pozostaje niewidoczna |
| Tożsamość | Klucz urządzenia; użytkownik – dopiero w aplikacji | Tożsamość użytkownika (SSO, MFA) i stan urządzenia przy każdym połączeniu |
| Ciągła weryfikacja | Brak – klucz ważny do odebrania | Polityki oceniane przy każdej sesji/żądaniu |
| Powierzchnia ataku | Otwarty port UDP 51822; WireGuard nie odpowiada na pakiety bez poprawnego klucza | Brak portów przychodzących (połączenia wychodzące do brokera) lub publiczny broker |
| Ruch boczny po przejęciu | Ograniczony do allowlisty firewalla (tu: jeden host i port) | Ograniczony do aplikacji przyznanych użytkownikowi |
| Złożoność / koszt | Mała: moduł jądra, kilka linii konfiguracji, brak dodatkowych serwerów | Większa: broker/proxy, IdP, agenci; często usługa zewnętrzna |
| Wydajność | Bardzo dobra, ruch L3 w jądrze | Zależna od brokera (dodatkowy przeskok) |
| Wsparcie protokołów | Dowolny ruch IP | Najlepiej HTTP(S); inne protokoły zależnie od rozwiązania |
| Odtwarzalność w labie | Pełna, offline, w kontenerach | Wymaga IdP i brokera; trudna bez Internetu |

**Uzasadnienie wyboru.** W izolowanym środowisku laboratoryjnym bez
Internetu WireGuard spełnia wymaganie A.SEC.2 przy minimalnej złożoności:
indywidualne klucze, natychmiastowe odebranie dostępu, kryptograficzne
powiązanie adresu z kluczem i spójność z tunelami site-to-site (ta sama
technologia, ten sam koncentrator). Brakujące elementy modelu Zero Trust
częściowo kompensujemy:

- zasadą najmniejszych uprawnień – klient osiąga jeden host i jeden port
  (PROXY-01:443), wymuszane na FW-EDGE, nie u klienta,
- uwierzytelnieniem użytkownika w aplikacji (`/app` na PROXY-01),
- logowaniem: adres VPN = użytkownik, logi FW-EDGE trafiają do SIEM (A.SEC.7).

W produkcji rekomendujemy ZTNA (lub VPN z MFA i oceną stanu urządzenia)
dla dostępu użytkowników do aplikacji webowych, a WireGuard pozostawiamy dla
tuneli site-to-site i dostępu technicznego.

## 6. Model operacyjny

| Rola | Prewencja / detekcja / reakcja |
|---|---|
| Prewencja | Allowlista F03/F04 na FW-EDGE, AllowedIPs /32, firewall hosta klienta, uwierzytelnienie w aplikacji |
| Detekcja | Logi `BEKOM FW-EDGE DROP` z `iifname wg-remote` (próby dostępu poza PROXY-01) → SIEM; brak handshake/nietypowy endpoint w `wg show` |
| Reakcja | Administrator sieci (moduł B) usuwa peera na FW-EDGE (minuty od zgłoszenia), SOC analizuje logi dla adresu 10.40.10.x |

| Kto | Kiedy | Jak |
|---|---|---|
| Administrator VPN | Przyjęcie/odejście pracownika, zmiana urządzenia | Wydanie/odebranie klucza (§4) |
| Administrator VPN | Okresowo | Rotacja kluczy, przegląd listy peerów vs lista pracowników |
| SOC | Alert z SIEM | Weryfikacja zdarzenia, zlecenie odebrania dostępu |

## 7. Scenariusze testowe

Skrypt `vpn/tests/test-ra.sh`; wyniki w `evidence/bekom-08/test-results.txt`.

| ID | Scenariusz | Oczekiwanie |
|---|---|---|
| R01 | Adresy `wg-remote` i `wg0` | PASS |
| R02 | Handshake na obu końcach | PASS |
| R03 | AllowedIPs EDGE = 10.40.10.10/32, klient = EDGE + PROXY-01; brak trasy domyślnej przez tunel | PASS |
| R04 | 6 różnych kluczy publicznych (site-to-site + remote); brak klucza prywatnego w plikach kontenera; firewall hosta | PASS |
| R05 | F03 REMOTE-01 → PROXY-01:443, F04 PROXY-01 → REMOTE-01:8443 | ALLOW |
| R06 | REMOTE-01 → WEB-01, DB-01, JUMP-01, BRANCH-01 przy działającej usłudze (kontrola z autoryzowanego źródła) | DROP |
| R07 | Skradziony klucz: klient z poszerzonymi AllowedIPs/trasami → WEB-01, DB-01, JUMP-01; podszycie się pod 10.40.10.99 | DROP |
| R08 | PROXY-01 → REMOTE-01 port inny niż 8443 | DROP |
| R09 | Usunięcie peera na EDGE → brak dostępu; ponowne nadanie → dostęp | DROP, potem ALLOW |

Scenariusz ARCH.9 „skradziony klucz VPN próbuje ruchu do zielonego lub
innego peera” jest pokryty przez R06 (BRANCH-01) i R07.
