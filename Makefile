SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

.DEFAULT_GOAL := help

.PHONY: help preflight build up down restart status healthcheck logs \
        test test-vlan test-routing test-firewall check-stopped test-integration build-siem test-siem test-siem-services build-hids test-hids build-nids test-nids

help:
	@echo "BEKOM - zarządzanie infrastrukturą"
	@echo ""
	@echo "make preflight      - sprawdzenie środowiska"
	@echo "make build          - budowanie obrazów"
	@echo "make build-siem     - przygotowanie obrazów SIEM i firewalli"
	@echo "make test-siem      - test rzeczywistych logów i korelacji"
	@echo "make test-siem-services - test panelu F14 i rzeczywistych logów hostów F16"
	@echo "make build-hids     - obrazy GREEN i HIDS oraz aktualizacja obrazu SIEM"
	@echo "make test-hids      - rejestracja, FIM, SSH, mTLS i izolacja HIDS"
	@echo "make build-nids     - obraz Suricata i aktualizacja SIEM"
	@echo "make test-nids      - rzeczywisty mirroring, alerty, mTLS i odporność"
	@echo "make up             - uruchomienie centrali i VPN"
	@echo "make up-local       - uruchomienie samej centrali"
	@echo "make test-integration - test rzeczywistych usług i VPN"
	@echo "make down           - zatrzymanie infrastruktury"
	@echo "make restart        - ponowne uruchomienie"
	@echo "make status         - stan infrastruktury"
	@echo "make healthcheck    - kontrola gotowości"
	@echo "make logs           - logi kontenerów"
	@echo "make test           - wszystkie testy modułu sieciowego"
	@echo "make test-vlan      - testy VLAN"
	@echo "make test-routing   - testy routingu"
	@echo "make test-firewall  - testy firewalli"

preflight:
	sudo ./scripts/preflight.sh

build:
	sudo ./scripts/build.sh

up:
	sudo ./scripts/up.sh

.PHONY: up-local
up-local:
	sudo ./scripts/up.sh --local-only

down:
	sudo ./scripts/down.sh

restart:
	$(MAKE) down
	$(MAKE) up

status:
	sudo ./scripts/status.sh

healthcheck:
	sudo ./scripts/healthcheck.sh

logs:
	sudo docker compose logs --tail=100
	sudo docker compose -f vpn/compose.yaml logs --tail=100

check-stopped:
	@if [ -n "$$(sudo docker compose ps -aq)" ]; then \
		echo "[ERROR] Najpierw wykonaj make down."; \
		exit 1; \
	fi
	@for BRIDGE in br-wan br-dmz br-core br-branch br-cloud; do \
		if ip link show "$$BRIDGE" >/dev/null 2>&1; then \
			echo "[ERROR] Istnieje $$BRIDGE."; \
			exit 1; \
		fi; \
	done

test-vlan: check-stopped
	mkdir -p evidence/bekom-01
	sudo ./network/tests/test-vlan.sh 2>&1 | tee evidence/bekom-01/test-results.txt

test-routing: check-stopped
	mkdir -p evidence/bekom-02
	sudo ./network/tests/test-routing.sh 2>&1 | tee evidence/bekom-02/test-results.txt

test-firewall: check-stopped
	mkdir -p evidence/bekom-03
	sudo docker compose -f network/tests/compose-firewall.yaml build wan01
	sudo ./network/tests/test-firewall.sh 2>&1 | tee evidence/bekom-03/test-results.txt

test:
	$(MAKE) test-vlan
	$(MAKE) test-routing
	$(MAKE) test-firewall

test-integration:
	sudo ./tests/test-integration.sh

build-siem:
	sudo ./security/siem/build.sh

test-siem:
	sudo python3 ./security/siem/tests/test-integrated.py

test-siem-services:
	sudo python3 ./security/siem/tests/test-services.py

build-hids:
	sudo ./security/hids/build.sh
	sudo docker compose build siem01

test-hids:
	sudo python3 ./security/hids/test-hids.py

build-nids:
	sudo ./security/nids/build.sh
	sudo docker compose build siem01

test-nids:
	sudo python3 ./security/nids/test-nids.py
