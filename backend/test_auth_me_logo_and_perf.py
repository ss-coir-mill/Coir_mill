import os
import sys
import uuid

os.environ.setdefault("ENV", "testing")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("DATABASE_URL", "sqlite:///./.pytest_auth_me_logo_stub.db")
os.environ.setdefault("SECRET_KEY", "pytest_auth_me_logo_secret")

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import auth
import database
import main
import models
from rbac import invalidate_permissions_cache
from services import schema_cache
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(main.app)


@pytest.fixture()
def auth_me_logo_env(tmp_path):
    db_file = tmp_path / f"auth_me_logo_{uuid.uuid4().hex[:8]}.db"
    test_engine = create_engine(
        f"sqlite:///{db_file.as_posix()}",
        connect_args={"check_same_thread": False},
    )
    TestSession = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)

    def _override_db():
        db = TestSession()
        try:
            yield db
        finally:
            db.close()

    prev_tenant = main.app.dependency_overrides.get(get_tenant_db)
    prev_reg = main.app.dependency_overrides.get(get_registry_db)
    prev_db = main.app.dependency_overrides.get(database.get_db)

    main.app.dependency_overrides[get_tenant_db] = _override_db
    main.app.dependency_overrides[get_registry_db] = _override_db
    main.app.dependency_overrides[database.get_db] = _override_db

    schema_cache._ONCE_GUARD_DONE.clear()
    schema_cache._TABLE_EXISTS_CACHE.clear()
    schema_cache._COLUMNS_CACHE.clear()
    invalidate_permissions_cache()
    models.Base.metadata.create_all(bind=test_engine)

    db = TestSession()
    try:
        org = models.Organisation(id=10, name="SS Group", code="SSG", status="Active")
        comp1 = models.Company(
            id=1,
            name="Alpha Coir Mill",
            code="ACM",
            organisation_id=10,
            logo_filename="/uploads/company_1_logo.png",
            status="Active",
            is_active=True,
        )
        comp2 = models.Company(
            id=2,
            name="Beta Fibre Works",
            code="BFW",
            organisation_id=10,
            logo_filename=None,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp1, comp2])

        pwd = auth.get_password_hash("Pass@123")
        super_admin = models.User(
            id=1,
            username="admin",
            name="System SuperAdmin",
            hashed_password=pwd,
            password_hash=pwd,
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
            status="Active",
        )
        mgr = models.User(
            id=2,
            username="comp_mgr",
            name="Company Manager",
            hashed_password=pwd,
            password_hash=pwd,
            role="Manager",
            organization_id=10,
            company_id=1,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        org_admin = models.User(
            id=3,
            username="org_owner",
            name="Org Owner",
            hashed_password=pwd,
            password_hash=pwd,
            role="Owner",
            organization_id=10,
            company_id=None,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([super_admin, mgr, org_admin])
        db.commit()
        yield db
    finally:
        db.close()
        if prev_tenant is not None:
            main.app.dependency_overrides[get_tenant_db] = prev_tenant
        else:
            main.app.dependency_overrides.pop(get_tenant_db, None)
        if prev_reg is not None:
            main.app.dependency_overrides[get_registry_db] = prev_reg
        else:
            main.app.dependency_overrides.pop(get_registry_db, None)
        if prev_db is not None:
            main.app.dependency_overrides[database.get_db] = prev_db
        else:
            main.app.dependency_overrides.pop(database.get_db, None)


def test_auth_me_includes_company_logo_filename_for_all_roles(auth_me_logo_env):
    for uname in ("admin", "comp_mgr", "org_owner"):
        token = auth.create_access_token(data={"sub": uname})
        res = client.get("/auth/me", headers={"Authorization": f"Bearer {token}"})
        assert res.status_code == 200, res.text
        body = res.json()
        comps = {c["id"]: c for c in body["companies"]}
        assert 1 in comps
        assert comps[1]["logo_filename"] == "/uploads/company_1_logo.png"
        if 2 in comps:
            assert comps[2]["logo_filename"] is None
