"""Chep lai chinh xac cac cot ma pgloader doc sai gia tri.

Driver MSSQL cua pgloader doc decimal/numeric/money qua float don (khoang 7 chu so
co nghia): 1234.56789 thanh 1234.5679, 99999.99999 thanh 100000 (va ALTER sang
numeric(10,5) sau do bao tran so). tinyint doc nhu so co dau: 255 thanh -1.
Bao cao dem dong khong thay gi vi so dong van khop.

Buoc nay doc lai cac cot do tu MSSQL duoi dang chuoi (CONVERT VARCHAR, khong qua
float), nap vao bang tam bang COPY roi UPDATE theo id nhung dong lech.
Phai chay TRUOC buoc fix: gia tri da bi lam tron co the vuot numeric(p,s).
"""
import csv
import io
from dataclasses import dataclass
from typing import Iterable, Protocol

from moodle_mssql2pg.discover import Discovered

SQL_TARGET_COLUMNS = (
    "SELECT a.attname, format_type(a.atttypid, a.atttypmod) "
    "FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid "
    "JOIN pg_namespace n ON n.oid = c.relnamespace "
    "WHERE n.nspname = '{schema}' AND c.relname = '{table}' "
    "AND a.attnum > 0 AND NOT a.attisdropped"
)


class SourceClient(Protocol):
    def stream(self, sql: str, size: int = 20_000) -> Iterable[list[tuple]]: ...


class TargetClient(Protocol):
    def fetch_values(self, sql: str) -> list[str]: ...
    def execute(self, sql: str) -> None: ...
    def execute_count(self, sql: str) -> int: ...
    def copy_rows(self, sql: str, buf) -> None: ...


@dataclass
class ExactResult:
    table: str
    rows_read: int
    rows_fixed: int
    skipped: str | None = None


def _q(ident: str) -> str:
    return '"' + ident.replace('"', '""') + '"'


def _mq(ident: str) -> str:
    return "[" + ident.replace("]", "]]") + "]"


def source_select(src_schema: str, table: str, columns: list[str]) -> str:
    # Style 2 cua money giu du 4 chu so thap phan; voi decimal/tinyint style bi bo qua.
    cols = ", ".join(f"CONVERT(VARCHAR(80), {_mq(c)}, 2)" for c in columns)
    return f"SELECT [id], {cols} FROM {_mq(src_schema)}.{_mq(table)}"


def update_statement(
    schema: str, table: str, columns: list[str], types: dict[str, str], temp: str
) -> str:
    sets = ", ".join(f"{_q(c)} = s.{_q(c)}::{types[c]}" for c in columns)
    differs = " OR ".join(
        f"t.{_q(c)} IS DISTINCT FROM s.{_q(c)}::{types[c]}" for c in columns
    )
    return (
        f"UPDATE {_q(schema)}.{_q(table)} t SET {sets} "
        f"FROM {_q(temp)} s WHERE t.id = s.id AND ({differs});"
    )


def _csv(rows: list[tuple]) -> io.StringIO:
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    for row in rows:
        writer.writerow(["\\N" if v is None else v for v in row])
    buf.seek(0)
    return buf


def recopy_table(
    src: SourceClient,
    dst: TargetClient,
    src_schema: str,
    schema: str,
    table: str,
    columns: list[str],
) -> ExactResult:
    types = dict(
        r.split("\t", 1)
        for r in dst.fetch_values(SQL_TARGET_COLUMNS.format(schema=schema, table=table))
    )
    if "id" not in types:
        return ExactResult(table, 0, 0, skipped="khong co cot id")
    columns = [c for c in columns if c in types]
    if not columns:
        return ExactResult(table, 0, 0, skipped="khong co cot tuong ung ben dich")

    temp = "_exact_" + table
    cols_ddl = ", ".join(f"{_q(c)} text" for c in columns)
    dst.execute(f"DROP TABLE IF EXISTS {_q(temp)};")
    dst.execute(f"CREATE UNLOGGED TABLE {_q(temp)} (id bigint PRIMARY KEY, {cols_ddl});")
    read = 0
    copy_sql = f"COPY {_q(temp)} FROM STDIN WITH (FORMAT csv, NULL '\\N')"
    try:
        for rows in src.stream(source_select(src_schema, table, columns)):
            dst.copy_rows(copy_sql, _csv(rows))
            read += len(rows)
        fixed = dst.execute_count(update_statement(schema, table, columns, types, temp))
    finally:
        dst.execute(f"DROP TABLE IF EXISTS {_q(temp)};")
    return ExactResult(table, read, fixed)


def run_exact(
    src: SourceClient, dst: TargetClient, src_schema: str, schema: str, disc: Discovered
) -> list[ExactResult]:
    return [
        recopy_table(src, dst, src_schema, schema, table, disc.exact_columns[table])
        for table in sorted(disc.exact_columns)
    ]
