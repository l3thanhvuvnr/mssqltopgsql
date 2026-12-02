import pytest


@pytest.fixture(autouse=True)
def _no_password_env(monkeypatch):
    # load_config() cho bien moi truong de len mat khau trong config: test khong duoc
    # phu thuoc (va khong duoc in ra) mat khau that cua may dang chay.
    monkeypatch.delenv("MSSQL_PASSWORD", raising=False)
    monkeypatch.delenv("PGSQL_PASSWORD", raising=False)
