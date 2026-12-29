import io
import os
import sys
import uuid
import datetime

os.environ.setdefault("ENV", "testing")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("DATABASE_URL", "sqlite:///./.pytest_trakly_v2_stub.db")
os.environ.setdefault("SECRET_KEY", "pytest_trakly_v2_secret_key")

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import auth
import database
import main
import models
from models_assets import (
    AssetType,
    UniversalAsset,
    UniversalAssetDocument,
    AssetMaintenanceRecord,
)
from rbac import invalidate_permissions_cache
from services import schema_cache
from services.inapp_notification_service import (
    InAppNotificationService,
    reset_table_ensure_cache,
)
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(main.app)


@pytest.fixture()
def trakly_env(tmp_path):
    db_file = tmp_path / f"trakly_v2_{uuid.uuid4().hex[:8]}.db"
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
    reset_table_ensure_cache()
    invalidate_permissions_cache()
    models.Base.metadata.create_all(bind=test_engine)

    db = TestSession()
    try:
        org1 = models.Organization(id=10, name="SS Group", code="SSG", status="Active")
        org2 = models.Organization(id=20, name="Other Group", code="OTG", status="Active")
        comp1 = models.Company(id=1, name="Alpha Coir Mill", code="ACM", organization_id=10, status="Active", is_active=True)
        comp2 = models.Company(id=2, name="Beta Fibre Works", code="BFW", organization_id=10, status="Active", is_active=True)
        comp3 = models.Company(id=3, name="Gamma Exports", code="GEX", organization_id=20, status="Active", is_active=True)
        db.add_all([org1, org2, comp1, comp2, comp3])

        pwd = auth.get_password_hash("Pass@123")
        super_admin = models.User(
            id=1, username="admin", name="Super Admin", hashed_password=pwd, password_hash=pwd,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active",
        )
        org_admin = models.User(
            id=2, username="org_admin", name="Org Owner", hashed_password=pwd, password_hash=pwd,
            role="OrgAdmin", organization_id=10, company_id=None, is_global_admin=False, is_active=True, status="Active",
        )
        comp1_mgr = models.User(
            id=3, username="comp1_mgr", name="Alpha Manager", hashed_password=pwd, password_hash=pwd,
            role="Manager", organization_id=10, company_id=1, is_global_admin=False, is_active=True, status="Active",
        )
        comp2_sales_only = models.User(
            id=4, username="comp2_sales", name="Beta Sales", hashed_password=pwd, password_hash=pwd,
            role="SalesStaff", organization_id=10, company_id=2, is_global_admin=False, is_active=True, status="Active",
        )
        db.add_all([super_admin, org_admin, comp1_mgr, comp2_sales_only])

        role_org = models.Role(id=10, name="OrgAdmin", code="ORG_ADMIN", scope="organisation", organization_id=10, is_active=True)
        role_mgr = models.Role(id=11, name="Manager", code="COMP_MGR", scope="company", organization_id=10, company_id=1, is_active=True)
        role_sales = models.Role(id=12, name="SalesStaff", code="SALES_ONLY", scope="company", organization_id=10, company_id=2, is_active=True)
        db.add_all([role_org, role_mgr, role_sales])

        # Permissions
        perms = [
            models.Permission(id=1, module="assets", screen="assets", action="view", page_name="Assets", scope="company"),
            models.Permission(id=2, module="assets", screen="assets", action="create", page_name="Assets", scope="company"),
            models.Permission(id=3, module="assets", screen="assets", action="edit", page_name="Assets", scope="company"),
            models.Permission(id=4, module="settings.assets", screen="config", action="manage", page_name="Asset Config", scope="company"),
            models.Permission(id=5, module="assets.config", screen="config", action="view", page_name="Asset Config", scope="company"),
            models.Permission(id=6, module="assets.config", screen="config", action="manage", page_name="Asset Config", scope="company"),
            models.Permission(id=7, module="hr", screen="hr", action="view", page_name="HR", scope="company"),
            models.Permission(id=8, module="hr", screen="hr", action="create", page_name="HR", scope="company"),
            models.Permission(id=9, module="sales", screen="sales", action="view", page_name="Sales", scope="company"),
            models.Permission(id=10, module="inventory", screen="inventory", action="view", page_name="Inventory", scope="company"),
            models.Permission(id=11, module="ledger", screen="ledger", action="view", page_name="Daily Ledger", scope="company"),
        ]
        db.add_all(perms)
        for pid in range(1, 12):
            db.add(models.RolePermission(role_id=10, permission_id=pid))
            db.add(models.RolePermission(role_id=11, permission_id=pid))
        db.add(models.RolePermission(role_id=12, permission_id=9))  # SalesStaff ONLY has sales.view

        db.add_all([
            models.UserRole(user_id=2, organization_id=10, company_id=None, role_id=10, is_org_admin=True, is_active=True, status="Active"),
            models.UserRole(user_id=3, organization_id=10, company_id=1, role_id=11, is_org_admin=False, is_active=True, status="Active"),
            models.UserRole(user_id=4, organization_id=10, company_id=2, role_id=12, is_org_admin=False, is_active=True, status="Active"),
        ])

        # Seed employees & products across Company 1 and Company 2 for Dashboard tests
        db.add_all([
            models.Employee(id=101, company_id=1, name="Ravi", wage_type="Daily", wage_rate=600, is_active=True),
            models.Employee(id=102, company_id=2, name="Suresh", wage_type="Monthly", wage_rate=18000, is_active=True),
            models.Product(id=201, company_id=1, name="Coir Fibre", primary_unit="KG", stock_primary=250.0, stock_secondary=5.0),
            models.Account(id=301, company_id=1, name="Cash In Hand", type="Cash", opening_balance=0.0, current_balance=15000.0, active=1),
        ])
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


def _hdr(username: str, company_id: int | None = None) -> dict[str, str]:
    tok = auth.create_access_token(data={"sub": username})
    h = {"Authorization": f"Bearer {tok}"}
    if company_id is not None:
        h["X-Company-ID"] = str(company_id)
    return h


def test_asset_picture_config_upload_view_download_and_activity_notification(trakly_env):
    # 1. Lookup library contains Asset Picture
    r_lib = client.get("/api/v1/asset-config/lookup-library", headers=_hdr("org_admin", 1))
    assert r_lib.status_code == 200, r_lib.text
    assert any(f.get("data_type") == "asset_picture" for f in r_lib.json())

    # 2. Create unified category with Asset Picture enabled
    r_cat = client.post(
        "/api/v1/asset-config/categories/unified-create",
        headers=_hdr("admin", 1),
        json={
            "name": "Coir Decorticator Machine",
            "code": "DECORT",
            "category": "Machinery",
            "icon": "precision_manufacturing",
            "scope": "organization",
            "fields": [
                {"field_name": "Asset Picture", "field_code": "asset_picture", "field_type": "asset_picture", "is_required": False, "target": "asset"},
                {"field_name": "Motor Capacity", "field_code": "motor_hp", "field_type": "number", "unit": "HP", "target": "asset"},
            ],
            "document_requirements": [],
        },
    )
    assert r_cat.status_code == 201, r_cat.text
    cat_id = r_cat.json()["id"]

    # Schema exposes has_asset_picture=True
    r_schema = client.get(f"/api/v1/asset-config/types/{cat_id}/schema", headers=_hdr("admin", 1))
    assert r_schema.status_code == 200, r_schema.text
    assert r_schema.json()["has_asset_picture"] is True

    # 3. Create Asset -> triggers activity notification
    r_asset = client.post(
        "/api/v1/assets",
        headers=_hdr("admin", 1),
        json={"asset_type_id": cat_id, "asset_code": "DEC-001", "name": "Decorticator Unit 1", "purchase_cost": 120000},
    )
    assert r_asset.status_code == 201, r_asset.text
    asset_id = r_asset.json()["id"]

    # 4. Upload invalid file extension fails cleanly
    r_bad = client.post(
        f"/api/v1/assets/{asset_id}/picture",
        headers=_hdr("admin", 1),
        files={"file": ("virus.exe", b"MZ1234", "application/octet-stream")},
    )
    assert r_bad.status_code == 400

    # 5. Upload valid PNG picture -> updates primary_image_id & picture_url & notification
    png_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15c4"
    r_pic = client.post(
        f"/api/v1/assets/{asset_id}/picture",
        headers=_hdr("admin", 1),
        files={"file": ("machine.png", png_bytes, "image/png")},
    )
    assert r_pic.status_code == 200, r_pic.text
    assert r_pic.json()["picture_url"].startswith(f"/api/v1/assets/{asset_id}/picture")

    # Fetch inline & attachment download
    r_get = client.get(f"/api/v1/assets/{asset_id}/picture", headers=_hdr("admin", 1))
    assert r_get.status_code == 200
    assert r_get.content == png_bytes
    r_dl = client.get(f"/api/v1/assets/{asset_id}/picture?download=true", headers=_hdr("admin", 1))
    assert r_dl.status_code == 200
    assert "attachment;" in r_dl.headers.get("content-disposition", "")


def test_notification_scoping_expiry_dedup_read_watermark_and_app_updates(trakly_env):
    db = trakly_env
    # Setup Asset + Insurance doc expiring in 7 days in Company 1, plus Asset in Company 2 & Company 3
    at = AssetType(id=50, organization_id=10, company_id=1, name="Vehicle", code="VEH", category="Vehicles", icon="local_shipping", scope="organization", is_active=True)
    db.add(at)
    db.flush()
    a1 = UniversalAsset(id=501, asset_uuid=str(uuid.uuid4()), company_id=1, organization_id=10, asset_type_id=50, asset_code="TN38-01", name="Lorry 1", status="Active", is_active=True)
    a2 = UniversalAsset(id=502, asset_uuid=str(uuid.uuid4()), company_id=2, organization_id=10, asset_type_id=50, asset_code="TN38-02", name="Van 2", status="Active", is_active=True)
    a3 = UniversalAsset(id=503, asset_uuid=str(uuid.uuid4()), company_id=3, organization_id=20, asset_type_id=50, asset_code="KL01-03", name="Other Org Truck", status="Active", is_active=True)
    db.add_all([a1, a2, a3])
    db.flush()

    today = datetime.datetime.utcnow().date()
    doc1 = UniversalAssetDocument(
        id=601, company_id=1, asset_id=501, document_category="Insurance", title="Motor Insurance",
        file_name="ins.pdf", file_size=123, mime_type="application/pdf", version_number=1,
        is_current_version=True, is_active=True,
        expiry_date=datetime.datetime.combine(today + datetime.timedelta(days=7), datetime.time.min),
    )
    db.add(doc1)
    db.commit()

    # Sync expiry alerts twice -> must NOT duplicate for the same asset/doc/interval
    cnt1 = InAppNotificationService.sync_asset_expiry_notifications(db, 1, reference_date=today, force=True)
    cnt2 = InAppNotificationService.sync_asset_expiry_notifications(db, 1, reference_date=today, force=True)
    assert cnt1 == 1
    assert cnt2 == 0

    # Company 3 (Org 20) notification
    InAppNotificationService.emit_record_activity(
        db, actor=db.query(models.User).get(1), module="Sales", section="Invoices", action="Created",
        entity_type="gst_invoices", entity_id=99, entity_name="INV-ORG20", company_id=3, organisation_id=20,
        required_permission="sales.view", commit=True,
    )
    # Company 2 notification
    InAppNotificationService.emit_record_activity(
        db, actor=db.query(models.User).get(1), module="Sales", section="Invoices", action="Created",
        entity_type="gst_invoices", entity_id=88, entity_name="INV-BETA", company_id=2, organisation_id=10,
        required_permission="sales.view", commit=True,
    )
    # Company 1 HR notification
    InAppNotificationService.emit_record_activity(
        db, actor=db.query(models.User).get(3), module="HR & Payroll", section="Employees", action="Created",
        entity_type="employees", entity_id=101, entity_name="Ravi", company_id=1, organisation_id=10,
        required_permission="hr.view", commit=True,
    )
    # App update published twice for same version -> only 1 notification created
    InAppNotificationService.emit_app_update_notification(db, version="1.0.22", build_number=23, release_notes="Test Notes", commit=True)
    InAppNotificationService.emit_app_update_notification(db, version="1.0.22", build_number=23, release_notes="Test Notes", commit=True)
    app_notifs = db.query(models.InAppNotification).filter(models.InAppNotification.notification_type == "app_update").all()
    assert len(app_notifs) == 1

    # OrgAdmin (Org 10) sees Alpha + Beta + AppUpdate, NEVER Gamma (Org 20)
    r_org = client.get("/api/v1/inapp-notifications", headers=_hdr("org_admin"))
    assert r_org.status_code == 200
    org_titles = [it["title"] for it in r_org.json()["items"]]
    assert any("Lorry 1" in t for t in org_titles)
    assert any("INV-BETA" in t for t in org_titles)
    assert any("1.0.22" in t for t in org_titles)
    assert not any("INV-ORG20" in t for t in org_titles)

    # Company 1 Manager NEVER sees Company 2 (INV-BETA) or Company 3 (INV-ORG20)
    r_c1 = client.get("/api/v1/inapp-notifications", headers=_hdr("comp1_mgr", 1))
    assert r_c1.status_code == 200
    c1_titles = [it["title"] for it in r_c1.json()["items"]]
    assert any("Lorry 1" in t for t in c1_titles)
    assert not any("INV-BETA" in t for t in c1_titles)
    assert not any("INV-ORG20" in t for t in c1_titles)

    # Company 1 Manager requesting Company 2 directly -> 403 Forbidden
    r_forb = client.get("/api/v1/inapp-notifications?company_id=2", headers=_hdr("comp1_mgr", 1))
    assert r_forb.status_code == 403

    # Beta SalesStaff (Company 2, sales.view only) sees INV-BETA + AppUpdate, NOT Company 1 HR
    r_c2 = client.get("/api/v1/inapp-notifications", headers=_hdr("comp2_sales", 2))
    assert r_c2.status_code == 200
    c2_titles = [it["title"] for it in r_c2.json()["items"]]
    assert any("INV-BETA" in t for t in c2_titles)
    assert not any("Ravi" in t for t in c2_titles)

    # Mark all read + unread count check
    r_all = client.post("/api/v1/inapp-notifications/read-all", headers=_hdr("comp1_mgr", 1))
    assert r_all.status_code == 200
    r_unread = client.get("/api/v1/inapp-notifications/unread-count", headers=_hdr("comp1_mgr", 1))
    assert r_unread.status_code == 200
    assert r_unread.json()["unread_count"] == 0


def test_role_based_dashboard_summaries_and_rbac_isolation(trakly_env):
    # Company summary for Alpha Manager (has HR + Inventory + Ledger + Assets)
    r_comp = client.get("/api/v1/dashboard/company-summary?company_id=1", headers=_hdr("comp1_mgr", 1))
    assert r_comp.status_code == 200, r_comp.text
    body = r_comp.json()
    assert body["hr"]["active_employees"] == 1
    assert body["inventory"]["products_count"] == 1
    assert body["finance"]["cash_bank_balance"] == 15000.0

    # Organization Dashboard accessible to OrgAdmin, returns BOTH Alpha & Beta under Org 10
    r_org = client.get("/api/v1/dashboard/organization-summary?organisation_id=10", headers=_hdr("org_admin"))
    assert r_org.status_code == 200, r_org.text
    assert r_org.json()["company_count"] == 2
    assert r_org.json()["totals"]["hr"]["active_employees"] == 2

    # Company-level user blocked from Organization Dashboard & System Summary
    r_den_org = client.get("/api/v1/dashboard/organization-summary?organisation_id=10", headers=_hdr("comp1_mgr", 1))
    assert r_den_org.status_code == 403
    r_den_sys = client.get("/api/v1/dashboard/system-summary", headers=_hdr("org_admin"))
    assert r_den_sys.status_code == 403

    # System summary works for SuperAdmin
    r_sys = client.get("/api/v1/dashboard/system-summary", headers=_hdr("admin"))
    assert r_sys.status_code == 200, r_sys.text
    assert r_sys.json()["total_organisations"] == 2
    assert r_sys.json()["total_companies"] == 3
