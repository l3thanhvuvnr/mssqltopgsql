# Makefile — chuyen database Moodle tu SQL Server sang PostgreSQL.
#
# Tool nay khong gan voi du an nao. Moi thu (ten container, cong, volume,
# thu muc output/backup) deu suy ra tu MOT file config duy nhat.
#
#   make config          -> tao config.yml
#   vi config.yml        -> dien ket noi + khoi project:
#   make all             -> build -> test-conn -> migrate -> verify
#
# Chay du an khac: make CFG=config.<ten>.yml <lenh>
# Chay `make` (hoac `make help`) de xem danh sach lenh.

CFG   ?= config.yml
FORCE ?=

# Sinh bien tu config.yml. Make tu chay lai rule nay khi config doi, roi
# khoi dong lai chinh no — nen cac bien ben duoi luon dung voi CFG hien tai.
# Ten file cache gan voi CFG de doi CFG khong an phai gia tri cu.
VARS := .cache/$(notdir $(CFG)).mk

ifneq ($(wildcard $(CFG)),)
$(VARS): $(CFG) scripts/cfg.py
	@mkdir -p $(dir $@)
	@python3 scripts/cfg.py $(CFG) --make > $@.tmp && mv $@.tmp $@
include $(VARS)
endif

COMPOSE = docker compose

# Dem CHINH XAC so dong tung bang (khong dung reltuples vi do chi la uoc luong).
COUNT_SQL = SELECT table_name||' '||(xpath('/row/c/text()', query_to_xml('SELECT count(*) AS c FROM public.'||quote_ident(table_name), false, true, '')))[1]::text FROM information_schema.tables WHERE table_schema='public' AND table_type='BASE TABLE' ORDER BY table_name;

DUMP_NAME ?= $(PG_DB)

.DEFAULT_GOAL := help
.PHONY: help info env config check-config build up down ps test-conn dry-run migrate \
        verify report errors psql dump dump-verify test clean reset destroy all

# docker compose doc .env de noi suy ${...} trong docker-compose.yml. Phai ghi
# lai MOI LAN, khong the gan vao timestamp cua config: chay xen ke hai du an
# thi .env cua lan truoc con nguyen va compose se thao tac nham container.
env: check-config
	@python3 scripts/cfg.py $(CFG) --make > .env

help: ## Hien thi danh sach lenh
	@echo "Moodle MSSQL -> PostgreSQL"
	@$(MAKE) --no-print-directory info
	@echo ""
	@grep -hE '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
	  | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-12s\033[0m %s\n",$$1,$$2}'
	@echo ""
	@echo "Lan dau chay:  make config  ->  sua $(CFG)  ->  make all"
	@echo "Du an khac  :  make CFG=config.<ten>.yml <lenh>"

info: ## Xem cau hinh dang dung
	@if [ ! -f $(CFG) ]; then echo "  (chua co $(CFG) — chay 'make config')"; else \
	  echo "  config     $(CFG)"; \
	  echo "  nguon      $(SRC_DB) @ $(SRC_HOST):$(SRC_PORT)"; \
	  echo "  dich       $(PG_DB) @ localhost:$(PG_PORT) (user $(PG_USER))"; \
	  echo "  container  $(PG_CONTAINER)   volume $(PG_VOLUME)"; \
	  echo "  output     $(OUT_DIR)/       backup $(DUMP_DIR)/"; \
	fi

config: ## Tao file config tu config.example.yml neu chua co
	@if [ -f $(CFG) ]; then \
	  echo "$(CFG) da co — khong ghi de."; \
	else \
	  cp config.example.yml $(CFG); \
	  echo "Da tao $(CFG). Mo ra dien host/user/password that va khoi project:."; \
	  echo "Mat khau dien NGUYEN BAN, khong percent-encode, khong chua '@' hay '/'."; \
	fi

check-config:
	@[ -f $(CFG) ] || { echo "Thieu $(CFG). Chay 'make config' roi dien thong tin."; exit 1; }

build: check-config env ## Build image migrator
	$(COMPOSE) build migrator

up: check-config env ## Bat container PostgreSQL va cho den khi san sang
	@mkdir -p $(OUT_DIR)
	@$(COMPOSE) up -d db
	@printf "Cho PostgreSQL san sang"
	@for i in $$(seq 1 60); do \
	  if [ "$$(docker inspect -f '{{.State.Health.Status}}' $(PG_CONTAINER) 2>/dev/null)" = healthy ]; then \
	    echo " — san sang."; exit 0; \
	  fi; \
	  printf "."; sleep 2; \
	done; \
	echo " — QUA THOI GIAN CHO. Xem log: docker logs $(PG_CONTAINER)"; exit 1

down: check-config env ## Dung container (du lieu van con trong volume)
	$(COMPOSE) down

ps: check-config env ## Trang thai container
	@$(COMPOSE) ps

test-conn: up ## Kiem tra ket noi toi ca MSSQL va PostgreSQL
	$(COMPOSE) run --rm migrator test

dry-run: up ## Sinh file .load de xem truoc, khong nap du lieu
	$(COMPOSE) run --rm migrator run --dry-run

migrate: up ## Chay migration day du (discover -> migrate -> fix -> verify)
	@$(COMPOSE) run --rm migrator run; rc=$$?; \
	if [ $$rc -ne 0 ]; then \
	  echo ""; \
	  echo "Tool bao FAIL (exit $$rc). Luu y: buoc verify lay so dong nguon tu"; \
	  echo "sys.partitions (uoc luong, chup luc bat dau). Neu database nguon dang"; \
	  echo "chay that thi cac bang ghi lien tuc luon bi bao mismatch du ban sao dung."; \
	  echo "Chay 'make verify' de dem chinh xac ca hai phia truoc khi ket luan."; \
	fi; \
	exit $$rc

verify: check-config ## Kiem chung doc lap: dem chinh xac COUNT(*) ca hai phia
	@bash verify_deep.sh $(CFG)

report: check-config ## Tom tat report.md cua lan chay gan nhat
	@[ -f $(OUT_DIR)/report.md ] || { echo "Chua co $(OUT_DIR)/report.md — chay 'make migrate' truoc."; exit 1; }
	@echo "Trang thai tung bang:"
	@awk -F'|' 'NR>6&&NF>=5{gsub(/^ +| +$$/,"",$$5); if($$5!="")c[$$5]++} \
	  END{for(k in c) printf "  %-18s %d\n",k,c[k]}' $(OUT_DIR)/report.md
	@echo ""
	@echo "Cac bang bi bao lech (dung 'make verify' de dem chinh xac):"
	@awk -F'|' 'NR>6&&NF>=5{gsub(/^ +| +$$/,"",$$5);gsub(/^ +| +$$/,"",$$2); \
	  gsub(/ /,"",$$3);gsub(/ /,"",$$4); if($$5=="mismatch"||$$5=="missing") \
	  printf "  %-42s nguon=%-9s dich=%-9s %s\n",$$2,$$3,$$4,$$5}' $(OUT_DIR)/report.md \
	  || echo "  (khong co)"

errors: check-config ## Tim loi trong log pgloader
	@if ! ls $(OUT_DIR)/*.load.log >/dev/null 2>&1; then \
	  echo "Chua co log — chay 'make migrate' truoc."; exit 0; fi; \
	known=$$(grep -hE "ERROR" $(OUT_DIR)/*.load.log 2>/dev/null | grep -c "42P07" || true); \
	other=$$(grep -hE "ERROR|KABOOM" $(OUT_DIR)/*.load.log 2>/dev/null | grep -vc "42P07" || true); \
	total=$$(ls $(OUT_DIR)/*.load.log | wc -l); \
	if [ "$$other" -gt 0 ]; then \
	  echo "CO $$other LOI THAT trong $$total log:"; \
	  grep -lE "ERROR|KABOOM" $(OUT_DIR)/*.load.log | head; \
	  echo "Xem chi tiet: less <ten-file>"; \
	else \
	  echo "Khong co loi that trong $$total log pgloader."; \
	fi; \
	if [ "$$known" -gt 0 ]; then \
	  echo ""; \
	  echo "($$known canh bao 42P07 'relation already exists' — pgloader dat ten index"; \
	  echo " kieu idx_<oid>_<ten-goc> roi PostgreSQL cat con 63 ky tu nen hai index"; \
	  echo " cat ra trung ten. Buoc fix da tao bu; 'make verify' doi chieu so index"; \
	  echo " hai phia de xac nhan.)"; \
	fi

psql: check-config ## Mo psql vao database dich
	docker exec -it $(PG_CONTAINER) psql -U $(PG_USER) -d $(PG_DB)

dump: check-config ## Xuat file .sql de restore len server khac
	@mkdir -p $(DUMP_DIR)
	@echo "Dang dump '$(PG_DB)' tu container $(PG_CONTAINER)..."
	@docker exec $(PG_CONTAINER) pg_dump -U $(PG_USER) -d $(PG_DB) \
	  --no-owner --no-privileges --encoding=UTF8 > $(DUMP_DIR)/$(DUMP_NAME).sql
	@tail -5 $(DUMP_DIR)/$(DUMP_NAME).sql | grep -q "dump complete" \
	  || { echo "LOI: dump khong hoan tat — file co the bi cat."; exit 1; }
	@# Ban tuong thich: bo \restrict/\unrestrict (psql cu khong hieu) va
	@# SET transaction_timeout (tham so chi co tu PostgreSQL 17).
	@sed -e '/^\\restrict /d' -e '/^\\unrestrict /d' \
	     -e '/^SET transaction_timeout = 0;$$/d' \
	     $(DUMP_DIR)/$(DUMP_NAME).sql > $(DUMP_DIR)/$(DUMP_NAME)-pg13-17.sql
	@# pigz nen da luong — voi dump nhieu GB nhanh hon gzip hang chuc lan.
	@GZ=$$(command -v pigz || command -v gzip); \
	  $$GZ -kf $(DUMP_DIR)/$(DUMP_NAME).sql $(DUMP_DIR)/$(DUMP_NAME)-pg13-17.sql
	@echo ""
	@ls -lh $(DUMP_DIR)/$(DUMP_NAME)*.sql $(DUMP_DIR)/$(DUMP_NAME)*.gz \
	  | awk '{printf "  %-46s %s\n",$$9,$$5}'
	@echo ""
	@echo "  server PostgreSQL 18 tro len  ->  $(DUMP_NAME).sql"
	@echo "  server PostgreSQL 13..17      ->  $(DUMP_NAME)-pg13-17.sql"
	@echo "  Kiem chung file dump          ->  make dump-verify"

dump-verify: check-config ## Restore file dump vao DB tam, doi chieu so dong roi xoa DB tam
	@[ -f $(DUMP_DIR)/$(DUMP_NAME).sql ] || \
	  { echo "Chua co $(DUMP_DIR)/$(DUMP_NAME).sql — chay 'make dump' truoc."; exit 1; }
	@echo "Tao database tam $(PG_DB)_verify va restore..."
	@docker exec -e PGOPTIONS=-cclient_min_messages=warning $(PG_CONTAINER) \
	  psql -U $(PG_USER) -d postgres -q \
	  -c "DROP DATABASE IF EXISTS $(PG_DB)_verify WITH (FORCE);" \
	  -c "CREATE DATABASE $(PG_DB)_verify OWNER $(PG_USER);"
	@docker exec -i $(PG_CONTAINER) psql -U $(PG_USER) -d $(PG_DB)_verify \
	  -v ON_ERROR_STOP=1 -q -o /dev/null < $(DUMP_DIR)/$(DUMP_NAME).sql
	@docker exec $(PG_CONTAINER) psql -U $(PG_USER) -d $(PG_DB) -tAc "$(COUNT_SQL)" > /tmp/.cnt_src
	@docker exec $(PG_CONTAINER) psql -U $(PG_USER) -d $(PG_DB)_verify -tAc "$(COUNT_SQL)" > /tmp/.cnt_dst
	@if diff -q /tmp/.cnt_src /tmp/.cnt_dst >/dev/null; then \
	  echo "OK — $$(wc -l < /tmp/.cnt_src) bang khop chinh xac tung dong."; \
	else \
	  echo "LECH — cac bang sau khac nhau:"; diff /tmp/.cnt_src /tmp/.cnt_dst | head -20; \
	fi
	@docker exec -e PGOPTIONS=-cclient_min_messages=warning $(PG_CONTAINER) \
	  psql -U $(PG_USER) -d postgres -q \
	  -c "DROP DATABASE IF EXISTS $(PG_DB)_verify WITH (FORCE);"
	@rm -f /tmp/.cnt_src /tmp/.cnt_dst
	@echo "Da xoa database tam."

test: ## Chay test suite cua tool
	@$(MAKE) --no-print-directory -C moodle-mssql2pg test

clean: check-config ## Xoa thu muc output (bat buoc truoc khi chay lai tu dau)
	@rm -f $(OUT_DIR)/*.load $(OUT_DIR)/*.log $(OUT_DIR)/migrate_state.json \
	       $(OUT_DIR)/discovered.json $(OUT_DIR)/report.md
	@echo "Da xoa $(OUT_DIR)/. Luu y: phai xoa migrate_state.json thi tool moi chay lai tu dau."

reset: check-config ## Xoa database dich + output de chay lai tu dau  [HOI XAC NHAN]
	@if [ "$(FORCE)" != "1" ]; then \
	  printf "Se XOA toan bo database '$(PG_DB)' va thu muc $(OUT_DIR)/. Go 'yes' de tiep tuc: "; \
	  read ans; [ "$$ans" = "yes" ] || { echo "Da huy — khong co gi bi xoa."; exit 1; }; \
	fi; \
	docker exec -e PGOPTIONS=-cclient_min_messages=warning $(PG_CONTAINER) \
	  psql -U $(PG_USER) -d postgres -q \
	  -c "DROP DATABASE IF EXISTS $(PG_DB) WITH (FORCE);" \
	  -c "CREATE DATABASE $(PG_DB) OWNER $(PG_USER);"
	@$(MAKE) --no-print-directory clean
	@echo "Da reset. Chay 'make migrate' de bat dau lai."

destroy: check-config env ## Xoa container VA volume — MAT TOAN BO DU LIEU  [HOI XAC NHAN]
	@if [ "$(FORCE)" != "1" ]; then \
	  printf "Se xoa container $(PG_CONTAINER) VA volume $(PG_VOLUME). Toan bo du lieu se MAT. Go 'DESTROY' de tiep tuc: "; \
	  read ans; [ "$$ans" = "DESTROY" ] || { echo "Da huy — khong co gi bi xoa."; exit 1; }; \
	fi; \
	$(COMPOSE) down -v

all: build test-conn migrate verify ## Chay tron bo: build -> test-conn -> migrate -> verify
