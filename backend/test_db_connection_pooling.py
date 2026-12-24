import os
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(__file__))

SCRATCH_DB = Path(os.environ.get("TEST_POOL_DB", Path(__file__).parent / ".pytest_db_pooling.db"))
if SCRATCH_DB.exists():
    SCRATCH_DB.unlink()

os.environ.setdefault("DATABASE_URL", f"sqlite:///{SCRATCH_DB.as_posix()}")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("ENV", "testing")
os.environ.setdefault("SECRET_KEY", "test_secret_key")

import auth
import database
import main as app_main
import models
from tenant_db_manager import TenantDatabaseManager, get_registry_db, get_tenant_db


def test_conservative_mysql_pool_settings(monkeypatch):
    monkeypatch.delenv("DB_POOL_SIZE", raising=False)
    monkeypatch.delenv("DB_MAX_OVERFLOW", raising=False)
    monkeypatch.delenv("DB_POOL_RECYCLE", raising=False)
    monkeypatch.delenv("DB_POOL_TIMEOUT", raising=False)

    cfg = database.build_mysql_engine_kwargs()
    assert cfg["pool_size"] == 5
    assert cfg["max_overflow"] == 2
    assert cfg["pool_pre_ping"] is True
    assert cfg["pool_recycle"] == 1800
    assert cfg["pool_timeout"] == 30
    assert cfg["pool_use_lifo"] is True


def test_mysql_1226_never_retried_and_transient_error_recovers():
    class FakePyMySQLErr(Exception):
        pass

    quota_exc = FakePyMySQLErr(
        1226,
        "User 'u528000132_ssms_user' has exceeded the 'max_connections_per_hour' resource (current value: 500)",
    )
    assert database.is_connection_quota_error(quota_exc) is True
    assert database.is_transient_connection_error(quota_exc) is False

    quota_calls = 0

    def _fail_quota():
        nonlocal quota_calls
        quota_calls += 1
        raise quota_exc

    with pytest.raises(FakePyMySQLErr):
        database.execute_with_bounded_retry(_fail_quota, max_attempts=3, base_delay=0.01)
    assert quota_calls == 1, "MySQL 1226 quota errors must never be retried"

    transient_calls = 0
    transient_exc = FakePyMySQLErr(2006, "MySQL server has gone away")
    assert database.is_transient_connection_error(transient_exc) is True

    def _flaky_transient():
        nonlocal transient_calls
        transient_calls += 1
        if transient_calls < 2:
            raise transient_exc
        return "recovered"

    assert (
        database.execute_with_bounded_retry(_flaky_transient, max_attempts=3, base_delay=0.01)
        == "recovered"
    )
    assert transient_calls == 2


def test_tenant_database_manager_reuses_shared_and_separate_engines(monkeypatch):
    central_url = "mysql+pymysql://u:p@srv1493.hstgr.io:3306/u528000132_ssms_db"
    monkeypatch.setenv("DATABASE_URL", central_url)
    monkeypatch.setattr(database, "SQLALCHEMY_DATABASE_URL", central_url)

    TenantDatabaseManager.reset_all_pools()
    try:
        comp_shared_a = SimpleNamespace(
            id=100008, db_name="u528000132_ssms_db", db_host=None, db_port=None, db_user=None, db_password_encrypted=None
        )
        comp_shared_b = SimpleNamespace(
            id=100009, db_name="", db_host=None, db_port=None, db_user=None, db_password_encrypted=None
        )

        assert TenantDatabaseManager.uses_shared_central_db(comp_shared_a) is True
        assert TenantDatabaseManager.uses_shared_central_db(comp_shared_b) is True
        assert TenantDatabaseManager.get_company_engine(comp_shared_a) is database.engine
        assert TenantDatabaseManager.get_company_engine(comp_shared_b) is database.engine

        comp_dedicated = SimpleNamespace(
            id=200001,
            db_name="tenant_dedicated_db",
            db_host="srv1493.hstgr.io",
            db_port=3306,
            db_user="u",
            db_password_encrypted="p",
        )
        assert TenantDatabaseManager.uses_shared_central_db(comp_dedicated) is False

        created_urls = []
        fake_engines = []

        class _FakeEngine:
            def __init__(self, url):
                self.url = url
                self.disposed = False

            def dispose(self):
                self.disposed = True

        def _fake_create_engine(url, **kwargs):
            created_urls.append((url, kwargs))
            eng = _FakeEngine(url)
            fake_engines.append(eng)
            return eng

        monkeypatch.setattr("tenant_db_manager.create_engine", _fake_create_engine)
        monkeypatch.setattr("tenant_db_manager.sessionmaker", lambda **kw: (lambda: kw))

        e1 = TenantDatabaseManager.get_company_engine(comp_dedicated)
        e2 = TenantDatabaseManager.get_company_engine(comp_dedicated)
        assert e1 is e2
        assert len(created_urls) == 1
        assert created_urls[0][1]["pool_size"] == 5
        assert created_urls[0][1]["max_overflow"] == 2
        assert created_urls[0][1]["pool_use_lifo"] is True

        TenantDatabaseManager.reset_all_pools()
        assert fake_engines[0].disposed is True
    finally:
        TenantDatabaseManager.reset_all_pools()


def test_health_endpoint_caches_connected_and_cools_down_on_1226(monkeypatch):
    connect_calls = 0

    class _FakeConn:
        def __enter__(self):
            return self

        def __exit__(self, *args):
            return False

        def execute(self, *_args, **_kwargs):
            return 1

    def _fake_connect():
        nonlocal connect_calls
        connect_calls += 1
        return _FakeConn()

    with app_main._HEALTH_LOCK:
        app_main._HEALTH_CACHE.update({"checked_at": 0.0, "database": None, "quota_blocked": False})

    monkeypatch.setenv("HEALTH_CHECK_CACHE_SECONDS", "15")
    monkeypatch.setenv("HEALTH_QUOTA_COOLDOWN_SECONDS", "60")
    monkeypatch.setattr(app_main.engine, "connect", _fake_connect)

    client = TestClient(app_main.app)
    r1 = client.get("/health")
    r2 = client.get("/health")
    r3 = client.get("/health")
    assert r1.status_code == 200 and r1.json()["database"] == "connected"
    assert r2.status_code == 200 and r2.json()["database"] == "connected"
    assert r3.status_code == 200 and r3.json()["database"] == "connected"
    assert connect_calls == 1

    r4 = client.get("/health?fresh=true")
    assert r4.status_code == 200 and r4.json()["database"] == "connected"
    assert connect_calls == 2

    # Simulate MySQL 1226 -> fail fast without retry, enter cooldown
    quota_calls = 0

    class _QuotaErr(Exception):
        pass

    def _fail_connect_1226():
        nonlocal quota_calls
        quota_calls += 1
        raise _QuotaErr(1226, "max_connections_per_hour")

    monkeypatch.setattr(app_main.engine, "connect", _fail_connect_1226)
    r5 = client.get("/health?fresh=true")
    r6 = client.get("/health")
    assert r5.status_code == 200
    assert "1226" in r5.json()["database"]
    assert r6.json()["database"] == r5.json()["database"]
    assert quota_calls == 1


def test_concurrent_requests_reuse_pool_and_preserve_tenant_isolation():
    eng = create_engine(
        f"sqlite:///{SCRATCH_DB.as_posix()}",
        connect_args={"check_same_thread": False},
    )
    TestingSession = sessionmaker(autocommit=False, autoflush=False, bind=eng)
    models.Base.metadata.create_all(bind=eng)

    db = TestingSession()
    try:
        org = models.Organization(id=7701, name="Pool Org", code="POOLORG")
        c1 = models.Company(id=7701, organization_id=7701, organisation_id=7701, name="Comp A", code="CA", is_active=True, status="Active")
        c2 = models.Company(id=7702, organization_id=7701, organisation_id=7701, name="Comp B", code="CB", is_active=True, status="Active")
        u = models.User(
            id=7701,
            username="pool_admin",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
            status="Active",
            organization_id=7701,
            company_id=7701,
        )
        e1 = models.Employee(id=7701, company_id=7701, name="Emp Comp A", wage_type="Daily", wage_rate=500, is_active=True)
        e2 = models.Employee(id=7702, company_id=7702, name="Emp Comp B", wage_type="Daily", wage_rate=600, is_active=True)
        db.add_all([org, c1, c2, u, e1, e2])
        db.commit()
    finally:
        db.close()

    closed_sessions = 0
    created_sessions = 0

    def _override_db():
        nonlocal created_sessions, closed_sessions
        s = TestingSession()
        created_sessions += 1
        try:
            yield s
        finally:
            s.close()
            closed_sessions += 1

    prev_db = app_main.app.dependency_overrides.get(database.get_db)
    app_main.app.dependency_overrides[database.get_db] = _override_db
    token = auth.create_access_token({"sub": "pool_admin"})
    client = TestClient(app_main.app)

    try:
        def _hit(cid: int):
            resp = client.get("/hr/employees", headers={"Authorization": f"Bearer {token}", "X-Company-ID": str(cid)})
            return resp.status_code, [row["name"] for row in resp.json()]

        with ThreadPoolExecutor(max_workers=6) as pool:
            futs = [pool.submit(_hit, 7701 if i % 2 == 0 else 7702) for i in range(12)]
            results = [f.result() for f in futs]

        for idx, (code, names) in enumerate(results):
            assert code == 200
            expected = ["Emp Comp A"] if idx % 2 == 0 else ["Emp Comp B"]
            assert names == expected

        # Each request opened only 1 shared registry/tenant session and closed every session cleanly
        assert created_sessions == 12
        assert closed_sessions == 12
    finally:
        if prev_db is not None:
            app_main.app.dependency_overrides[database.get_db] = prev_db
        else:
            app_main.app.dependency_overrides.pop(database.get_db, None)
        eng.dispose()
        if SCRATCH_DB.exists():
            try:
                SCRATCH_DB.unlink()
            except Exception:
                pass
