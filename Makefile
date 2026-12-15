SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

.DEFAULT_GOAL := help

.PHONY: help preflight build up down restart status healthcheck logs \
        test test-vlan test-routing test-firewall check-stopped

help:
	@echo "BEKOM - zarządzanie infrastrukturą"
	@echo ""
	@echo "make preflight      - sprawdzenie środowiska"
	@echo "make build          - budowanie obrazów"
	@echo "make up             - uruchomienie infrastruktury"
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
	sudo docker compose build

up:
	sudo ./scripts/up.sh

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

check-stopped:
	@if [ -n "$$(sudo docker compose ps -aq)" ]; then \
		echo "[ERROR] Najpierw wykonaj make down."; \
		exit 1; \
	fi
	@for BRIDGE in br-wan br-dmz br-core; do \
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
