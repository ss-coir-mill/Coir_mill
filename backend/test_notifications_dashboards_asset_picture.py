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
            models.Permission(id=1, permission_code="assets.view", module="assets", screen="assets", action="view", page_name="Assets", scope="company"),
            models.Permission(id=2, permission_code="assets.create", module="assets", screen="assets", action="create", page_name="Assets", scope="company"),
            models.Permission(id=3, permission_code="assets.edit", module="assets", screen="assets", action="edit", page_name="Assets", scope="company"),
            models.Permission(id=4, permission_code="settings.assets.manage", module="settings.assets", screen="config", action="manage", page_name="Asset Config", scope="company"),
            models.Permission(id=5, permission_code="assets.config.view", module="assets.config", screen="config", action="view", page_name="Asset Config", scope="company"),
            models.Permission(id=6, permission_code="assets.config.manage", module="assets.config", screen="config", action="manage", page_name="Asset Config", scope="company"),
            models.Permission(id=7, permission_code="hr.view", module="hr", screen="hr", action="view", page_name="HR", scope="company"),
            models.Permission(id=8, permission_code="hr.create", module="hr", screen="hr", action="create", page_name="HR", scope="company"),
            models.Permission(id=9, permission_code="sales.view", module="sales", screen="sales", action="view", page_name="Sales", scope="company"),
            models.Permission(id=10, permission_code="inventory.view", module="inventory", screen="inventory", action="view", page_name="Inventory", scope="company"),
            models.Permission(id=11, permission_code="ledger.view", module="ledger", screen="ledger", action="view", page_name="Daily Ledger", scope="company"),
            models.Permission(id=12, permission_code="hr.employees.edit", module="hr.employees", screen="employees", action="edit", page_name="Employees", scope="company"),
            models.Permission(id=13, permission_code="ledger.create", module="ledger", screen="ledger", action="create", page_name="Daily Ledger", scope="company"),
            models.Permission(id=14, permission_code="ledger.update", module="ledger", screen="ledger", action="update", page_name="Daily Ledger", scope="company"),
            models.Permission(id=15, permission_code="ledger.read", module="ledger", screen="ledger", action="read", page_name="Daily Ledger", scope="company"),
        ]
        db.add_all(perms)
        for pid in range(1, 16):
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


def test_notification_actor_profile_pic_existing_asset_picture_employee_avatar_and_ledger_attachment(trakly_env):
    db = trakly_env

    # 1. Notification resolves live User.profile_pic and omits app_update from available_types
    mgr = db.query(models.User).filter(models.User.id == 3).first()
    mgr.profile_pic = "/auth/profile/picture/avatar_3_live.png"
    db.commit()
    InAppNotificationService.emit_record_activity(
        db,
        actor=mgr,
        module="HR & Payroll",
        section="Employees",
        action="Updated",
        entity_type="employees",
        entity_id=101,
        entity_name="Ravi",
        company_id=1,
        organisation_id=10,
        required_permission="hr.view",
        commit=True,
    )
    r_notif = client.get("/api/v1/inapp-notifications", headers=_hdr("comp1_mgr", 1))
    assert r_notif.status_code == 200, r_notif.text
    notif_body = r_notif.json()
    assert "app_update" not in notif_body.get("available_types", [])
    ravi_notif = next(it for it in notif_body["items"] if "Ravi" in (it.get("title") or ""))
    assert ravi_notif["actor_profile_pic"] == "/auth/profile/picture/avatar_3_live.png"

    # 2. Existing asset created BEFORE Asset Picture was added to category still gets has_asset_picture=True
    r_cat = client.post(
        "/api/v1/asset-config/categories/unified-create",
        headers=_hdr("admin", 1),
        json={
            "name": "Baling Press Old",
            "code": "BALER",
            "category": "Machinery",
            "icon": "precision_manufacturing",
            "scope": "organization",
            "fields": [
                {"field_name": "Capacity", "field_code": "cap_t", "field_type": "number", "unit": "T", "target": "asset"},
            ],
            "document_requirements": [],
        },
    )
    assert r_cat.status_code == 201, r_cat.text
    cat_id = r_cat.json()["id"]
    r_old_schema = client.get(f"/api/v1/asset-config/types/{cat_id}/schema", headers=_hdr("admin", 1))
    assert r_old_schema.status_code == 200
    assert r_old_schema.json()["has_asset_picture"] is False
    old_ver = r_old_schema.json()["version_number"]

    # Admin enables Asset Picture later on live category -> version_id=old_ver MUST still report has_asset_picture=True
    from models_assets import AssetFieldDefinition
    db.add(
        AssetFieldDefinition(
            asset_type_id=cat_id,
            company_id=1,
            scope="organization",
            field_name="Asset Picture",
            field_code="asset_picture",
            field_type="asset_picture",
            is_required=False,
            target="asset",
            is_active=True,
        )
    )
    db.commit()
    r_snap_after = client.get(
        f"/api/v1/asset-config/types/{cat_id}/schema?version_id={old_ver}",
        headers=_hdr("admin", 1),
    )
    assert r_snap_after.status_code == 200, r_snap_after.text
    assert r_snap_after.json()["has_asset_picture"] is True

    # 3. Employee Profile Picture CRUD + Download + Delete + Tenant isolation
    png_bytes = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15c4"
    r_emp_bad = client.post(
        "/hr/employees/101/profile-picture",
        headers=_hdr("comp1_mgr", 1),
        files={"file": ("bad.exe", b"MZ1234", "application/octet-stream")},
    )
    assert r_emp_bad.status_code == 400

    r_emp_up = client.post(
        "/hr/employees/101/profile-picture",
        headers=_hdr("comp1_mgr", 1),
        files={"file": ("ravi_photo.png", png_bytes, "image/png")},
    )
    assert r_emp_up.status_code == 200, r_emp_up.text
    emp_pic_url = r_emp_up.json()["profile_pic"]
    assert emp_pic_url.startswith("/hr/employees/101/profile-picture/emp_1_101_")

    # Unauthenticated image fetch (used by Flutter NetworkImage / browser <img>) must succeed without 401
    r_emp_img = client.get(emp_pic_url)
    assert r_emp_img.status_code == 200
    assert r_emp_img.content == png_bytes

    # Both unauthenticated (Flutter NetworkImage/<img>) and authenticated download must succeed
    r_emp_img = client.get(emp_pic_url)
    assert r_emp_img.status_code == 200
    assert r_emp_img.content == png_bytes

    r_emp_get = client.get(f"{emp_pic_url}?download=1", headers=_hdr("comp1_mgr", 1))
    assert r_emp_get.status_code == 200
    assert r_emp_get.content == png_bytes
    assert "attachment;" in r_emp_get.headers.get("content-disposition", "")

    # Cross-company upload blocked
    r_emp_cross = client.post(
        "/hr/employees/102/profile-picture",
        headers=_hdr("comp1_mgr", 1),
        files={"file": ("ravi.png", png_bytes, "image/png")},
    )
    assert r_emp_cross.status_code == 404

    r_emp_del = client.delete("/hr/employees/101/profile-picture", headers=_hdr("comp1_mgr", 1))
    assert r_emp_del.status_code == 200
    assert r_emp_del.json()["profile_pic"] is None

    # 4. Daily Ledger General Transaction Attachment upload, save, list, download & company isolation
    pdf_bytes = b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF"
    r_att_bad = client.post(
        "/ledger/transactions/upload-attachment",
        headers=_hdr("comp1_mgr", 1),
        files={"file": ("script.sh", b"echo hi", "text/x-sh")},
    )
    assert r_att_bad.status_code == 400

    r_att_up = client.post(
        "/ledger/transactions/upload-attachment",
        headers=_hdr("comp1_mgr", 1),
        files={"file": ("bill_receipt.pdf", pdf_bytes, "application/pdf")},
    )
    assert r_att_up.status_code == 200, r_att_up.text
    att_path = r_att_up.json()["attachment_path"]
    assert att_path.startswith("/ledger/transactions/attachments/ledger_c1_")

    r_txn = client.post(
        "/ledger/multi-transactions",
        headers=_hdr("comp1_mgr", 1),
        json={
            "txn_date": "2026-12-29",
            "txn_type": "Debit",
            "module": "General",
            "category": "Repairs & Upkeep",
            "detail": "Motor rewind bill",
            "amount": 500.0,
            "attachment_path": att_path,
            "payment_splits": [
                {"payment_account_id": 301, "payment_account": "Cash In Hand", "amount": 500.0, "payment_mode": "Cash"}
            ],
        },
    )
    assert r_txn.status_code == 200, r_txn.text
    assert r_txn.json()["transactions"][0]["attachment_path"] == att_path

    r_att_dl = client.get(f"{att_path}?download=1", headers=_hdr("comp1_mgr", 1))
    assert r_att_dl.status_code == 200
    assert r_att_dl.content == pdf_bytes
    assert "attachment;" in r_att_dl.headers.get("content-disposition", "")

    # Company 2 user cannot read Company 1 ledger attachment
    r_att_forb = client.get(f"{att_path}", headers=_hdr("org_admin", 2))
    assert r_att_forb.status_code in (403, 404)


def test_notification_action_configuration_enforcement_rbac_permission_tree_and_media_backfill(trakly_env, tmp_path):
    db = trakly_env
    import permission_registry
    from models_assets import AssetType, UniversalAsset, UniversalAssetDocument
    from services.media_storage_service import backfill_disk_media_to_db, get_media_blob

    # 1. Verify Role Permission Tree sync preserves existing grants and registers all new permissions cleanly
    sync_stats = permission_registry.sync_permissions(db)
    val = permission_registry.validate_permissions(db)
    assert val["is_valid"] is True, f"Missing permissions: {val['missing_from_database']}"
    db_codes = {p.permission_code for p in db.query(models.Permission).all()}
    expected_new = {
        "settings.notification_config.view",
        "settings.notification_config.manage",
        "notifications.view",
        "notifications.mark_read",
        "notifications.manage",
        "hr.employees.photo.view",
        "hr.employees.photo.upload",
        "lookup.employee_type.view",
        "lookup.employee_type.create",
        "lookup.employee_type.edit",
        "lookup.employee_type.status",
        "assets.picture.view",
        "assets.picture.upload",
        "assets.config.picture",
        "ledger.vouchers.document.view",
        "ledger.vouchers.document.upload",
        "settings.organisation.logo.view",
        "settings.organisation.logo.upload",
        "system.dashboard.org.view",
        "system.dashboard.org.select_company",
        "app.download",
    }
    assert expected_new.issubset(db_codes)
    # Existing SalesStaff manual grant (sales.view only) MUST remain intact and NOT get admin/manage perms
    sales_role_pids = {
        rp.permission_id for rp in db.query(models.RolePermission).filter(models.RolePermission.role_id == 12).all()
    }
    sales_codes = {
        p.permission_code for p in db.query(models.Permission).filter(models.Permission.id.in_(sales_role_pids)).all()
    }
    assert "sales.view" in sales_codes
    assert "settings.notification_config.manage" not in sales_codes

    # 2. Unauthorized user blocked from Notification Configuration GET/PUT
    r_unauth_get = client.get(
        "/api/v1/inapp-notifications/action-config?scope=company&company_id=2",
        headers=_hdr("comp2_sales", 2),
    )
    assert r_unauth_get.status_code == 403

    r_low_sys = client.put(
        "/api/v1/inapp-notifications/action-config",
        headers=_hdr("comp1_mgr", 1),
        json={"scope": "system", "items": [{"action_key": "hr.employees.create", "enabled": False}]},
    )
    assert r_low_sys.status_code == 403

    r_cross_comp = client.put(
        "/api/v1/inapp-notifications/action-config",
        headers=_hdr("comp1_mgr", 1),
        json={"scope": "company", "company_id": 2, "items": [{"action_key": "hr.employees.create", "enabled": False}]},
    )
    assert r_cross_comp.status_code == 403

    # Grant Manager preferences.manage (or settings.notification_config.manage) -> can manage Company 1 config
    p_notif_cfg = db.query(models.Permission).filter(
        models.Permission.permission_code == "settings.notification_config.manage"
    ).first()
    db.add(models.RolePermission(role_id=11, permission_id=p_notif_cfg.id))
    db.commit()
    invalidate_permissions_cache()

    r_cfg_get = client.get(
        "/api/v1/inapp-notifications/action-config?scope=company&company_id=1",
        headers=_hdr("comp1_mgr", 1),
    )
    assert r_cfg_get.status_code == 200, r_cfg_get.text
    assert any(it["action_key"] == "hr.employees.create" and it["enabled"] is True for it in r_cfg_get.json()["items"])

    # 3. Disable hr.employees.create, assets.expiry_reminder, and system.app_update
    r_cfg_put = client.put(
        "/api/v1/inapp-notifications/action-config",
        headers=_hdr("comp1_mgr", 1),
        json={
            "scope": "company",
            "company_id": 1,
            "items": [
                {"action_key": "hr.employees.create", "enabled": False},
                {"action_key": "assets.expiry_reminder", "enabled": False},
            ],
        },
    )
    assert r_cfg_put.status_code == 200, r_cfg_put.text

    # Emit disabled business action -> MUST NOT create notification
    mgr_user = db.query(models.User).filter(models.User.id == 3).first()
    suppressed = InAppNotificationService.emit_record_activity(
        db,
        actor=mgr_user,
        module="HR & Payroll",
        section="Employees",
        action="Created",
        entity_type="employees",
        entity_id=777,
        entity_name="Silent Worker",
        company_id=1,
        organisation_id=10,
        required_permission="hr.view",
        commit=True,
    )
    assert suppressed is None

    # Asset expiry reminder disabled -> sync creates 0 rows
    at = AssetType(id=81, company_id=1, name="Boiler", code="BLR", category="Machinery", icon="bolt", scope="company", is_active=True)
    db.add(at)
    db.flush()
    db.add(UniversalAsset(id=801, asset_uuid=str(uuid.uuid4()), company_id=1, organization_id=10, asset_type_id=81, asset_code="BLR-1", name="Boiler 1", status="Active", is_active=True))
    db.flush()
    db.add(UniversalAssetDocument(
        id=802, company_id=1, asset_id=801, document_category="Safety", title="Boiler Cert",
        file_name="cert.pdf", file_size=64, mime_type="application/pdf", version_number=1,
        is_current_version=True, is_active=True,
        expiry_date=datetime.datetime.combine(datetime.date.today() + datetime.timedelta(days=5), datetime.time.min),
    ))
    db.commit()
    assert InAppNotificationService.sync_asset_expiry_notifications(db, 1, force=True) == 0

    # Mandatory security alert MUST ALWAYS emit even when other notifications are disabled
    sec_notif = InAppNotificationService.emit(
        db,
        title="Password Changed",
        message="Security alert: password was updated.",
        module="Security",
        section="Credentials",
        action="Updated",
        notification_type="security_mandatory",
        company_id=1,
        organisation_id=10,
        actor=mgr_user,
        commit=True,
    )
    assert sec_notif is not None

    # Re-enable hr.employees.create -> immediate effect without restart
    client.put(
        "/api/v1/inapp-notifications/action-config",
        headers=_hdr("comp1_mgr", 1),
        json={"scope": "company", "company_id": 1, "items": [{"action_key": "hr.employees.create", "enabled": True}]},
    )
    re_enabled = InAppNotificationService.emit_record_activity(
        db,
        actor=mgr_user,
        module="HR & Payroll",
        section="Employees",
        action="Created",
        entity_type="employees",
        entity_id=778,
        entity_name="Active Worker",
        company_id=1,
        organisation_id=10,
        required_permission="hr.view",
        commit=True,
    )
    assert re_enabled is not None

    # 4. Safe non-destructive disk media backfill into DB
    upload_root = tmp_path / "uploads"
    (upload_root / "logos").mkdir(parents=True, exist_ok=True)
    legacy_logo = upload_root / "logos" / "legacy_org_99.png"
    legacy_bytes = b"\x89PNG\r\n\x1a\nLEGACY"
    legacy_logo.write_bytes(legacy_bytes)
    bf_stats = backfill_disk_media_to_db(db, base_upload_dir=str(upload_root))
    assert bf_stats["migrated"] == 1
    assert legacy_logo.exists()  # Disk file NOT deleted
    stored = get_media_blob(db, storage_key="legacy_org_99.png", media_category="org_logo")
    assert stored is not None and stored[0] == legacy_bytes
