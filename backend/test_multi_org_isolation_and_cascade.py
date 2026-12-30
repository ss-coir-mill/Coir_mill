import os
import sys
import uuid
import datetime

os.environ.setdefault("ENV", "testing")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("DATABASE_URL", "sqlite:///./.pytest_multi_org_stub.db")
os.environ.setdefault("SECRET_KEY", "pytest_multi_org_secret_key")

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import auth
import database
import main
import models
from models_assets import (
    AssetType,
    AssetTypeVersion,
    UniversalAsset,
    UniversalAssetDocument,
    AssetDocumentBlob,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
)
from rbac import invalidate_permissions_cache
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(main.app)


@pytest.fixture()
def multi_org_env(tmp_path):
    db_file = tmp_path / f"multi_org_{uuid.uuid4().hex[:8]}.db"
    test_engine = create_engine(
        f"sqlite:///{db_file.as_posix()}",
        connect_args={"check_same_thread": False},
    )

    @event.listens_for(test_engine, "connect")
    def _set_sqlite_pragma(dbapi_connection, connection_record):
        cursor = dbapi_connection.cursor()
        cursor.execute("PRAGMA foreign_keys=ON")
        cursor.close()

    TestSession = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)
    models.Base.metadata.create_all(bind=test_engine)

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
    invalidate_permissions_cache()

    db = TestSession()
    try:
        # Org A (SS Group) & Company 100
        org_a = models.Organization(organization_id=100, org_name="Org Alpha", code="ORGA", is_active=1)
        org_b = models.Organization(organization_id=200, org_name="Org Beta", code="ORGB", is_active=1)
        db.add_all([org_a, org_b])
        db.flush()

        comp_a = models.Company(id=100, name="Alpha Co 1", code="A1", organization_id=100, is_active=True, status="Active")
        comp_b = models.Company(id=200, name="Beta Co 1", code="B1", organization_id=200, is_active=True, status="Active")
        db.add_all([comp_a, comp_b])
        db.flush()

        # SuperAdmin, Org B Owner (should NEVER cross into Org A!), Org A Admin
        u_super = models.User(
            id=1, username="sys_super", name="Super", hashed_password=auth.get_password_hash("pw"),
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active",
        )
        u_owner_b = models.User(
            id=20, username="owner_b", name="Owner B", hashed_password=auth.get_password_hash("pw"),
            role="Owner", is_global_admin=False, organization_id=200, company_id=200,
            is_active=True, status="Active",
        )
        u_org_admin_a = models.User(
            id=10, username="admin_a", name="Admin A", hashed_password=auth.get_password_hash("pw"),
            role="OrgAdmin", is_global_admin=False, organization_id=100, company_id=None,
            is_active=True, status="Active",
        )
        db.add_all([u_super, u_owner_b, u_org_admin_a])
        db.flush()

        # Permissions & Roles
        p_emp_view = models.Permission(module="hr.employees", action="view", permission_code="hr.employees.view", description="View emp")
        p_emp_edit = models.Permission(module="hr.employees", action="edit", permission_code="hr.employees.edit", description="Edit emp")
        p_emp_del = models.Permission(module="hr.employees", action="delete", permission_code="hr.employees.delete", description="Del emp")
        p_sales = models.Permission(module="sales.customers", action="read", permission_code="sales.customers.read", description="View cust")
        p_audit = models.Permission(module="system", action="audit.view", permission_code="system.audit.view", description="Audit")
        db.add_all([p_emp_view, p_emp_edit, p_emp_del, p_sales, p_audit])
        db.flush()

        r_super = models.Role(id=1, name="SuperAdmin", code="super_admin", scope="system", is_system_role=True, is_active=True, status="Active")
        r_b = models.Role(id=20, name="OwnerB", code="owner_b", scope="organisation", organization_id=200, is_active=True, status="Active")
        r_a = models.Role(id=10, name="OrgAdminA", code="org_admin_a", scope="organisation", organization_id=100, is_active=True, status="Active")
        db.add_all([r_super, r_b, r_a])
        db.flush()

        for p in (p_emp_view, p_emp_edit, p_emp_del, p_sales):
            db.add(models.RolePermission(role_id=20, role_name="OwnerB", permission_id=p.id))
        db.add(models.RolePermission(role_id=10, role_name="OrgAdminA", permission_id=p_audit.id))

        now = datetime.datetime.now(datetime.timezone.utc)
        db.add_all([
            models.UserRole(user_id=1, role_id=1, start_date=now, is_active=True, status="Active"),
            models.UserRole(user_id=20, role_id=20, organization_id=200, company_id=200, is_org_admin=True, start_date=now, is_active=True, status="Active"),
            models.UserRole(user_id=10, role_id=10, organization_id=100, is_org_admin=True, start_date=now, is_active=True, status="Active"),
        ])

        # Tenant-isolated operational rows
        db.add_all([
            models.Employee(id=101, company_id=100, name="Alpha Emp", phone="111", wage_type="Daily", wage_rate=500.0, is_active=True),
            models.Employee(id=201, company_id=200, name="Beta Emp", phone="222", wage_type="Daily", wage_rate=600.0, is_active=True),
            models.Client(id=101, company_id=100, company_name="Alpha Client", contact_person="Alpha", phone="111", address="Addr A"),
            models.Client(id=201, company_id=200, company_name="Beta Client", contact_person="Beta", phone="222", address="Addr B"),
            models.Transaction(id=101, company_id=100, txn_date="2026-12-01", txn_type="Income", category="Sales", amount=9999.0, description="Alpha secret"),
            models.Transaction(id=201, company_id=200, txn_date="2026-12-01", txn_type="Income", category="Sales", amount=100.0, description="Beta tx"),
            models.AuditLog(organisation_id=100, company_id=100, user_id=10, username="admin_a", action="CREATE", entity_type="clients", entity_id="101"),
            models.AuditLog(organisation_id=200, company_id=200, user_id=20, username="owner_b", action="CREATE", entity_type="clients", entity_id="201"),
        ])
        db.commit()
    finally:
        db.close()

    try:
        yield TestSession
    finally:
        for dep, prev in ((get_tenant_db, prev_tenant), (get_registry_db, prev_reg), (database.get_db, prev_db)):
            if prev is None:
                main.app.dependency_overrides.pop(dep, None)
            else:
                main.app.dependency_overrides[dep] = prev
        test_engine.dispose()


def _headers(username: str, company_id: int) -> dict:
    tok = auth.create_access_token({"sub": username})
    return {"Authorization": f"Bearer {tok}", "X-Company-ID": str(company_id)}


def test_org_owner_cannot_bypass_into_other_org_company(multi_org_env):
    # Org B Owner forging X-Company-ID: 100 MUST be blocked (403)
    h_forged = _headers("owner_b", 100)
    r_sales = client.get("/sales/clients", headers=h_forged)
    assert r_sales.status_code == 403, f"Expected 403, got {r_sales.status_code}: {r_sales.text}"

    r_sync = client.post("/sync/query", json={"table": "employees"}, headers=h_forged)
    assert r_sync.status_code == 403, r_sync.text

    # Global SuperAdmin can legitimately access Company 100
    r_super = client.get("/sales/clients", headers=_headers("sys_super", 100))
    assert r_super.status_code == 200
    assert [c["company_name"] for c in r_super.json()] == ["Alpha Client"]


def test_sync_query_raw_query_update_delete_tenant_isolation(multi_org_env):
    h_b = _headers("owner_b", 200)

    # 1. /sync/query omitting WHERE company_id MUST only return Beta rows (201) and never Alpha (101)
    q_emp = client.post("/sync/query", json={"table": "employees"}, headers=h_b)
    assert q_emp.status_code == 200, q_emp.text
    assert [r["id"] for r in q_emp.json()] == [201]

    # 2. /sync/query on users MUST strip hashed_password
    q_users = client.post("/sync/query", json={"table": "users"}, headers=h_b)
    assert q_users.status_code == 200, q_users.text
    for u in q_users.json():
        assert "hashed_password" not in u

    # 3. /sync/raw-query missing company_id scope on transactions MUST be 403
    rq_unscoped = client.post("/sync/raw-query", json={"sql": "SELECT id, amount FROM transactions"}, headers=h_b)
    assert rq_unscoped.status_code == 403, rq_unscoped.text

    # 4. /sync/raw-query trying to read Alpha's company_id=100 MUST be 403
    rq_cross = client.post(
        "/sync/raw-query",
        json={"sql": "SELECT id, amount FROM transactions WHERE company_id = ?", "args": [100]},
        headers=h_b,
    )
    assert rq_cross.status_code == 403, rq_cross.text

    # 5. /sync/raw-query properly scoped to company_id=200 works and sees only Beta
    rq_ok = client.post(
        "/sync/raw-query",
        json={"sql": "SELECT id, company_id, amount FROM transactions WHERE company_id = ?", "args": [200]},
        headers=h_b,
    )
    assert rq_ok.status_code == 200, rq_ok.text
    assert [r["id"] for r in rq_ok.json()] == [201]

    # 6. /sync/raw-query stacked statement or UNION blocked
    assert client.post("/sync/raw-query", json={"sql": "SELECT 1; DELETE FROM users"}, headers=h_b).status_code == 403
    assert client.post("/sync/raw-query", json={"sql": "SELECT id FROM users UNION SELECT id FROM organizations"}, headers=h_b).status_code == 403

    # 7. /sync/update with wildcard where='1=1' MUST only affect Beta (201), never Alpha (101)
    upd = client.post(
        "/sync/update",
        json={"table": "employees", "values": {"phone": "999"}, "where": "1=1"},
        headers=h_b,
    )
    assert upd.status_code == 200, upd.text
    assert upd.json()["rows_affected"] == 1

    # Verify Alpha Emp phone is untouched
    TestSession = multi_org_env
    db = TestSession()
    try:
        alpha_emp = db.query(models.Employee).filter(models.Employee.id == 101).first()
        beta_emp = db.query(models.Employee).filter(models.Employee.id == 201).first()
        assert alpha_emp.phone == "111"
        assert beta_emp.phone == "999"
    finally:
        db.close()


def test_audit_and_role_dual_company_org_column_and_cascade_deletion(multi_org_env):
    TestSession = multi_org_env

    # Org A Admin with Company.organisation_id == None (organization_id == 100) still resolves Org A logs properly
    r_audit = client.get("/audit-logs", headers=_headers("admin_a", 100))
    assert r_audit.status_code == 200, r_audit.text
    ids = [int(x["entity_id"]) for x in r_audit.json()]
    assert 101 in ids and 201 not in ids

    # Test cascade deletion on a disposable Company 300 under Org 200 with modern Universal Assets, Blobs, Period, Party
    db = TestSession()
    try:
        comp_c = models.Company(id=300, name="Beta Disposable", code="B2", organization_id=200, is_active=True, status="Active")
        db.add(comp_c)
        db.flush()
        at = AssetType(id=50, organization_id=200, company_id=300, name="Machine", code="MACHINE_50", category="Plant", is_active=True)
        db.add(at)
        db.flush()
        atv = AssetTypeVersion(id=50, asset_type_id=50, version_number=1, schema_snapshot_json="{}")
        db.add(atv)
        db.flush()
        ua = UniversalAsset(id=50, asset_uuid="uuid-50", company_id=300, organization_id=200, asset_type_id=50, category_version_id=50, asset_code="M-50", name="Spinner")
        db.add(ua)
        db.flush()
        uad = UniversalAssetDocument(id=50, company_id=300, asset_id=50, document_category="General", title="Manual", file_name="m.pdf", file_size=100, mime_type="application/pdf")
        db.add(uad)
        db.flush()
        db.add(AssetDocumentBlob(document_id=50, blob_data=b"pdfbytes"))
        now_dt = datetime.datetime.now(datetime.timezone.utc)
        mr = AssetMaintenanceRecord(id=50, company_id=300, asset_id=50, maintenance_code="M-1", maintenance_type="Service", maintenance_date=now_dt, total_cost=100.0)
        db.add(mr)
        db.flush()
        db.add(AssetMaintenanceParticular(maintenance_id=50, item_description="Belt", amount=100.0))
        db.add(AssetMaintenancePayment(voucher_number="V-50", company_id=300, maintenance_id=50, payment_date=now_dt, payment_account="Cash", amount=100.0))
        db.add(models.OtherParty(id=50, company_id=300, name="Temp Party"))
        fp = models.FinancialPeriod(id=50, organisation_id=200, company_id=300, name="FY26", start_date="2026-04-01", end_date="2027-03-31", status="Open")
        db.add(fp)
        db.flush()
        db.add(models.PeriodOpeningBalance(organisation_id=200, company_id=300, period_id=50, entity_type="other_party", entity_id=50, opening_balance=10, balance_direction="Credit", opening_date="2026-04-01", source_type="MANUAL"))
        db.commit()
    finally:
        db.close()

    from routers.organisation_router import _execute_company_cascade_deletion
    db = TestSession()
    try:
        _execute_company_cascade_deletion(db, 300)
        db.commit()
        assert db.query(models.Company).filter(models.Company.id == 300).first() is None
        assert db.query(UniversalAsset).filter(UniversalAsset.company_id == 300).first() is None
        assert db.query(models.OtherParty).filter(models.OtherParty.company_id == 300).first() is None
        # Sibling companies 100 and 200 remain 100% intact
        assert db.query(models.Company).filter(models.Company.id.in_([100, 200])).count() == 2
        assert db.query(models.Employee).filter(models.Employee.id.in_([101, 201])).count() == 2
    finally:
        db.close()
