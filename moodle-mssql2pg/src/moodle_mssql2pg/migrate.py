import json
import os
import subprocess
from typing import Protocol

from moodle_mssql2pg.generate import LoadFile

_ORDER = {"schema_only": 0, "data": 1, "large": 2}


class PgloaderRunner(Protocol):
    def run(self, load_path: str, env: dict[str, str], log_path: str) -> int: ...


class MigrateError(Exception):
    def __init__(self, filename: str):
        super().__init__(f"pgloader thất bại ở file: {filename}")
        self.filename = filename


class State:
    def __init__(self, path: str):
        self.path = path
        self.done: set[str] = set()
        if os.path.exists(path):
            with open(path, encoding="utf-8") as fh:
                self.done = set(json.load(fh))

    def is_done(self, name: str) -> bool:
        return name in self.done

    def mark(self, name: str) -> None:
        self.done.add(name)
        with open(self.path, "w", encoding="utf-8") as fh:
            json.dump(sorted(self.done), fh)


def order_load_files(load_files: list[LoadFile]) -> list[LoadFile]:
    return sorted(load_files, key=lambda lf: _ORDER[lf.kind])


class SubprocessPgloaderRunner:
    """Real runner: invokes the pgloader binary."""

    def __init__(self, pgloader_bin: str = "pgloader", heap_mb: int = 4096):
        self.pgloader_bin = pgloader_bin
        self.heap_mb = heap_mb

    def command(self, load_path: str) -> list[str]:
        return [self.pgloader_bin, "--dynamic-space-size", str(self.heap_mb), load_path]

    def run(self, load_path: str, env: dict[str, str], log_path: str) -> int:
        # stdin=DEVNULL: khi het heap SBCL mo trinh go loi ldb va CHO nhap lenh — voi
        # stdin la terminal thi treo vo han. Gap EOF thi ldb thoat voi ma loi.
        with open(log_path, "w", encoding="utf-8") as log:
            proc = subprocess.run(
                self.command(load_path),
                env=env,
                stdin=subprocess.DEVNULL,
                stdout=log,
                stderr=subprocess.STDOUT,
            )
        if proc.returncode == 0 and _log_has_fatal(log_path):
            return 1
        return proc.returncode


def _log_has_fatal(log_path: str) -> bool:
    with open(log_path, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    return "Heap exhausted" in text or "Welcome to LDB" in text


def migrate(
    load_files: list[LoadFile],
    runner: PgloaderRunner,
    tdsport: int,
    out_dir: str,
    state: State | None = None,
) -> list[str]:
    os.makedirs(out_dir, exist_ok=True)
    env = dict(os.environ)
    env["TDSPORT"] = str(tdsport)

    ran: list[str] = []
    for lf in order_load_files(load_files):
        if state and state.is_done(lf.filename):
            continue
        log_path = os.path.join(out_dir, f"{lf.filename}.log")
        code = runner.run(os.path.join(out_dir, lf.filename), env, log_path)
        if code != 0:
            raise MigrateError(lf.filename)
        if state:
            state.mark(lf.filename)
        ran.append(lf.filename)
    return ran
