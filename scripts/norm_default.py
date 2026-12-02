"""Chuan hoa gia tri DEFAULT cua cot de so MSSQL voi PostgreSQL.

Doc dong "bang|cot|default" tu stdin, in lai voi default da chuan hoa:
  MSSQL ((0)) / ('') / (N'abc')      -> 0 / '' / 'abc'
  PostgreSQL '0'::smallint / 0.0000  -> 0
  nextval('...')                     -> rong (ben MSSQL la IDENTITY, khong co default)
"""
import re
import sys

_CAST = re.compile(r"::[a-z ]+(\(\d+(,\d+)?\))?$")
_NUM = re.compile(r"^-?\d+(\.\d+)?$")


def norm(value: str) -> str:
    v = value.strip()
    if v.upper() == "NULL" or v.startswith("nextval("):
        return ""
    while True:
        prev = v
        v = _CAST.sub("", v)
        if v.startswith("(") and v.endswith(")"):
            v = v[1:-1]
        if v.startswith("N'"):
            v = v[1:]
        if v == prev:
            break
    if len(v) >= 2 and v[0] == v[-1] == "'" and _NUM.match(v[1:-1]):
        v = v[1:-1]
    if _NUM.match(v):
        v = repr(float(v)).removesuffix(".0") if "." in v else str(int(v))
    return v


for line in sys.stdin:
    line = line.rstrip("\r\n")
    if line.count("|") < 2:
        continue
    table, column, default = line.split("|", 2)
    print(f"{table}|{column}|{norm(default)}")
