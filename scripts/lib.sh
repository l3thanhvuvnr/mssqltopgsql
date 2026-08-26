# Nap cau hinh cho cac script shell. Dung chung mot nguon voi Makefile va
# docker-compose.yml (scripts/cfg.py) nen khong co cho nao hardcode ten du an.
#
#   source "$(dirname "$0")/scripts/lib.sh"
#   load_cfg                    # dung $CFG, mac dinh config.yml
#
# Sau khi goi, cac bien nay san sang: PROJECT PG_CONTAINER PG_NETWORK PG_PORT
# PG_DB PG_USER PG_PASSWORD PG_VOLUME OUT_DIR DUMP_DIR SRC_HOST SRC_PORT
# SRC_DB SRC_USER SRC_PASSWORD SRC_SCHEMA
load_cfg() {
  CFG="${CFG:-config.yml}"
  [ -f "$CFG" ] || {
    echo "Thieu $CFG. Chay 'make config' roi dien thong tin, hoac dat CFG=<file>." >&2
    exit 1
  }
  eval "$(python3 "$(dirname "${BASH_SOURCE[0]}")/cfg.py" "$CFG" --sh)" || exit 1
}
