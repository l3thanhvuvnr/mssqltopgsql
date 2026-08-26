#!/usr/bin/env python3
"""Doc config.yml -> bien moi truong cho Makefile va docker compose.

Moi thu (ten container, cong, volume, thu muc output) deu suy ra tu mot file
config duy nhat, nen khong con cho nao hardcode ten du an.
"""
import shlex
import sys
from pathlib import Path

import yaml


def die(msg: str) -> None:
    sys.stderr.write(f"config khong hop le: {msg}\n")
    raise SystemExit(1)


# Gia tri mac dinh cho khoi `project:`. Khoa = ten truong trong config,
# gia tri = ham suy ra tu phan con lai khi nguoi dung khong khai bao.
def derive(cfg: dict) -> dict:
    target = cfg.get("target_pgsql") or {}
    src = cfg.get("source_mssql") or {}
    proj = cfg.get("project") or {}

    name = proj.get("name")
    if not name:
        # Suy tu ten database dich: moodle_prod -> moodle-prod
        db = target.get("db")
        if not db:
            die("thieu 'project.name' va cung khong co 'target_pgsql.db' de suy ra")
        name = str(db).replace("_", "-")

    tuning = proj.get("tuning") or {}
    return {
        "PROJECT": name,
        "PG_CONTAINER": proj.get("container") or name,
        "PG_IMAGE": proj.get("pg_image") or "postgres:18",
        "PG_PORT": proj.get("pg_port") or 5432,
        # Ten volume ghi TUYET DOI (khong de compose tu them tien to du an).
        # Doi ten volume = container khoi dong voi database rong, nen mac dinh
        # phai on dinh va cac du an cu phai khai bao dung ten volume dang dung.
        "PG_VOLUME": proj.get("pg_volume") or f"{name}_pgdata",
        "OUT_DIR": proj.get("output_dir") or "output",
        "DUMP_DIR": proj.get("backup_dir") or "backup",
        "PG_MAX_LOCKS": tuning.get("max_locks_per_transaction", 512),
        "PG_SHARED_BUFFERS": tuning.get("shared_buffers", "512MB"),
        "PG_MAINT_WORK_MEM": tuning.get("maintenance_work_mem", "1GB"),
        "PG_MAX_WAL_SIZE": tuning.get("max_wal_size", "4GB"),
        "PG_DB": target.get("db") or die("thieu 'target_pgsql.db'"),
        "PG_USER": target.get("user") or die("thieu 'target_pgsql.user'"),
        "PG_PASSWORD": target.get("password") or die("thieu 'target_pgsql.password'"),
        "SRC_HOST": src.get("host", "?"),
        "SRC_PORT": src.get("port", "?"),
        "SRC_DB": src.get("db", "?"),
        "SRC_USER": src.get("user", ""),
        "SRC_PASSWORD": src.get("password", ""),
        "SRC_SCHEMA": src.get("schema", "dbo"),
        # Compose dat ten network mac dinh la "<du-an>_default".
        "PG_NETWORK": proj.get("network") or f"{name}_default",
    }


def main() -> None:
    if len(sys.argv) < 3 or sys.argv[2] not in ("--make", "--sh"):
        sys.stderr.write("dung: cfg.py <config.yml> --make|--sh\n")
        sys.stderr.write("  --make  KEY=value  (Makefile va .env cua docker compose)\n")
        sys.stderr.write("  --sh    KEY='value' da quote de shell script eval\n")
        raise SystemExit(2)

    path = Path(sys.argv[1])
    if not path.is_file():
        die(f"khong tim thay {path}")

    cfg = yaml.safe_load(path.read_text(encoding="utf-8")) or {}
    if not isinstance(cfg, dict):
        die(f"{path} khong phai YAML dang key: value")

    out = derive(cfg)
    out["CONFIG_FILE"] = path.name

    if sys.argv[2] == "--sh":
        # Quote day du: mat khau co the chua ky tu dac biet cua shell.
        for key, value in out.items():
            print(f"{key}={shlex.quote(str(value))}")
        return

    for key, value in out.items():
        # Khong quote: ca Make lan docker compose deu doc nguyen van den het dong.
        print(f"{key}={value}")


if __name__ == "__main__":
    main()
