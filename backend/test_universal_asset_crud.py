"""
Automated Unit & Integration Tests for Universal Asset CRUD Router (Phase 5).
SS Coir Account Manager.

Tests:
1. Registering an asset with core specs and dynamic field values
2. Querying asset list with search and category filtering
3. Retrieving 360° asset profile with typed dynamic values
4. Updating asset core attributes and dynamic EAV values
5. Cross-company multi-tenant isolation and anti-ID spoofing (404 response)
6. Safe deletion guard with historical records (Decision 08)
7. RBAC mutation lockout for ReadOnly users

Runs in an isolated SQLite database using FastAPI TestClient with StaticPool.
"""

import os
import sys
import pytest
from datetime import datetime
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

sys.path.insert(0, os.path.abspath("backend"))

from database import Base, get_db
import auth
import models
from models_assets import AssetType, AssetSection, AssetFieldDefinition, UniversalAsset, AssetFieldValue, AssetMaintenanceRecord
from main import app

test_engine = create_engine(
    "sqlite:///:memory:",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)


@pytest.fixture(scope="module")
def client():
    Base.metadata.create_all(bind=test_engine)

    def override_get_db():
        db = TestingSessionLocal()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db

    db = TestingSessionLocal()

    # Seed Organization & Companies
    org = models.Organization(org_name="SS Group Global", code="SSGG")
    db.add(org)
    db.flush()

    comp1 = models.Company(name="SS Coir Mill Unit 1", code="UNIT1", organization_id=org.organization_id)
    comp2 = models.Company(name="SS Coir Mill Unit 2 (Rival)", code="UNIT2", organization_id=org.organization_id)
    db.add_all([comp1, comp2])
    db.flush()

    # Seed Admin User
    admin = models.User(
        id=1,
        username="admin",
        hashed_password=auth.get_password_hash("admin123"),
        company_id=comp1.id,
        role="SuperAdmin",
        is_active=True
    )
    # Seed Viewer User
    viewer = models.User(
        id=99,
        username="viewer",
        hashed_password=auth.get_password_hash("view123"),
        company_id=comp1.id,
        role="ReadOnly",
        is_active=True
    )
    db.add_all([admin, viewer])
    db.flush()

    # Seed Driver Employee
    emp = models.Employee(
        company_id=comp1.id,
        name="Murugan Driver",
        designation="Senior Driver",
        phone="9876543210"
    )
    db.add(emp)
    db.flush()

    # Seed Vehicle Asset Type with fields
    v_type = AssetType(
        company_id=comp1.id,
        name="Logistics Vehicle",
        code="VEHICLE",
        category="Vehicle",
        icon="local_shipping",
        scope="company",
        is_active=True
    )
    db.add(v_type)
    db.flush()

    sec1 = AssetSection(
        asset_type_id=v_type.id,
        name="General Registration",
        section_code="VEH_GEN",
        sort_order=10
    )
    db.add(sec1)
    db.flush()

    f1 = AssetFieldDefinition(
        asset_type_id=v_type.id,
        section_id=sec1.id,
        field_name="Odometer (KM)",
        field_code="odometer_km",
        field_type="number",
        sort_order=1
    )
    f2 = AssetFieldDefinition(
        asset_type_id=v_type.id,
        section_id=sec1.id,
        field_name="Fuel Type",
        field_code="fuel_type",
        field_type="dropdown",
        options_json='["Diesel", "Petrol"]',
        sort_order=2
    )
    db.add_all([f1, f2])

    db.commit()
    db.close()

    test_client = TestClient(app)
    yield test_client

    app.dependency_overrides.clear()


def get_token(client, username, password):
    resp = client.post("/auth/token", data={"username": username, "password": password})
    return resp.json()["access_token"]


def test_01_create_asset_with_dynamic_attributes(client):
    """Test registering a new Universal Asset with dynamic field values."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # Get Field definitions
    db = TestingSessionLocal()
    f_km = db.query(AssetFieldDefinition).filter_by(field_code="odometer_km").first()
    f_fuel = db.query(AssetFieldDefinition).filter_by(field_code="fuel_type").first()
    v_type = db.query(AssetType).filter_by(code="VEHICLE").first()
    emp = db.query(models.Employee).first()
    db.close()

    payload = {
        "asset_type_id": v_type.id,
        "asset_code": "TN-38-BZ-4500",
        "name": "Tata LPK 1618 Tipper",
        "description": "Heavy transport tipper for raw husk transport",
        "model": "LPK 1618",
        "serial_number": "ENG-998822",
        "location": "Pollachi Main Shed",
        "purchase_cost": 2800000.0,
        "purchase_date": "2024-05-10T00:00:00",
        "status": "Active",
        "assigned_to_id": emp.id,
        "field_values": [
            {"field_def_id": f_km.id, "value_number": 38400.0},
            {"field_def_id": f_fuel.id, "value_text": "Diesel"}
        ]
    }

    resp = client.post("/api/v1/assets", headers=headers, json=payload)
    assert resp.status_code == 201, resp.text
    asset = resp.json()

    assert asset["asset_code"] == "TN-38-BZ-4500"
    assert asset["name"] == "Tata LPK 1618 Tipper"
    assert asset["purchase_cost"] == 2800000.0
    assert asset["assigned_to_name"] == "Murugan Driver"
    assert len(asset["field_values"]) == 2

    km_val = next(fv for fv in asset["field_values"] if fv["field_code"] == "odometer_km")
    assert km_val["display_value"] == "38400"
    assert km_val["value_number"] == 38400.0


def test_02_list_assets_with_filtering(client):
    """Test querying the asset registry with category and search filters."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # 1. Unfiltered list
    resp = client.get("/api/v1/assets", headers=headers)
    assert resp.status_code == 200
    assets = resp.json()
    assert len(assets) >= 1
    assert any(a["asset_code"] == "TN-38-BZ-4500" for a in assets)

    # 2. Filter by search term
    search_resp = client.get("/api/v1/assets?search=Tipper", headers=headers)
    assert search_resp.status_code == 200
    matched = search_resp.json()
    assert len(matched) == 1
    assert matched[0]["name"] == "Tata LPK 1618 Tipper"

    # 3. Search with non-matching term
    empty_resp = client.get("/api/v1/assets?search=NonExistentMachine", headers=headers)
    assert empty_resp.status_code == 200
    assert len(empty_resp.json()) == 0


def test_03_get_asset_detail_360_profile(client):
    """Test retrieving full 360 profile with dynamic attributes and counts."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    assets = client.get("/api/v1/assets", headers=headers).json()
    asset_id = assets[0]["id"]

    resp = client.get(f"/api/v1/assets/{asset_id}", headers=headers)
    assert resp.status_code == 200
    detail = resp.json()

    assert detail["id"] == asset_id
    assert detail["asset_type_name"] == "Logistics Vehicle"
    assert detail["documents_count"] == 0
    assert detail["maintenance_records_count"] == 0
    assert len(detail["field_values"]) == 2


def test_04_update_asset_and_dynamic_values(client):
    """Test updating core specifications and dynamic field values non-destructively."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    assets = client.get("/api/v1/assets", headers=headers).json()
    asset_id = assets[0]["id"]

    db = TestingSessionLocal()
    f_km = db.query(AssetFieldDefinition).filter_by(field_code="odometer_km").first()
    db.close()

    # Update odometer reading and status
    update_payload = {
        "location": "Coimbatore Repair Yard",
        "status": "Under Maintenance",
        "field_values": [
            {"field_def_id": f_km.id, "value_number": 42100.0}
        ]
    }

    resp = client.put(f"/api/v1/assets/{asset_id}", headers=headers, json=update_payload)
    assert resp.status_code == 200
    updated = resp.json()

    assert updated["location"] == "Coimbatore Repair Yard"
    assert updated["status"] == "Under Maintenance"

    km_val = next(fv for fv in updated["field_values"] if fv["field_code"] == "odometer_km")
    assert km_val["value_number"] == 42100.0
    assert km_val["display_value"] == "42100"


def test_05_anti_id_spoofing_cross_tenant_isolation(client):
    """
    Test that attempting to access Company 1's asset from Company 2
    returns HTTP 404 (not 403), preventing ID enumeration.
    """
    token = get_token(client, "admin", "admin123")
    headers_comp2 = {"Authorization": f"Bearer {token}", "X-Company-Id": "2"}

    # Company 1 asset ID = 1
    resp = client.get("/api/v1/assets/1", headers=headers_comp2)
    assert resp.status_code == 404
    assert resp.json()["detail"] == "Asset not found."


def test_06_safe_deletion_guard_with_maintenance_history(client):
    """
    Test Decision 08 safeguard:
    When an asset has linked maintenance records, hard deletion is blocked,
    and status is safely transitioned to 'Decommissioned'.
    """
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # Add a mock maintenance record to asset 1
    db = TestingSessionLocal()
    maint = AssetMaintenanceRecord(
        company_id=1,
        asset_id=1,
        maintenance_code="MNT-TEST-001",
        maintenance_type="Periodic Service",
        maintenance_date=datetime(2026, 10, 20),
        status="Completed",
        total_cost=4500.0
    )
    db.add(maint)
    db.commit()
    db.close()

    # Attempt deletion
    del_resp = client.delete("/api/v1/assets/1", headers=headers)
    assert del_resp.status_code == 200
    del_data = del_resp.json()
    assert del_data["status"] == "decommissioned"
    assert "Decision 08 safeguard" in del_data["message"]

    # Verify asset is still in database with Decommissioned status
    asset_detail = client.get("/api/v1/assets/1", headers=headers).json()
    assert asset_detail["status"] == "Decommissioned"
    assert asset_detail["is_active"] is False


def test_07_rbac_read_only_lockout(client):
    """Test that ReadOnly users cannot create or modify assets."""
    token = get_token(client, "viewer", "view123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # Allowed to view
    view_resp = client.get("/api/v1/assets", headers=headers)
    assert view_resp.status_code == 200

    # Forbidden to create
    create_resp = client.post(
        "/api/v1/assets",
        headers=headers,
        json={"asset_type_id": 1, "asset_code": "HACK-01", "name": "Unauthorized Asset"}
    )
    assert create_resp.status_code == 403
    assert "Read-only access" in create_resp.json()["detail"]


def test_08_asset_documents_visibility_rbac_mime_and_download(client):
    """Verify document upload (no requirement_id), MIME inference, visibility, download, RBAC, and soft-delete."""
    import io
    import permission_registry
    from rbac import invalidate_permissions_cache

    db = TestingSessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        doc_role = db.query(models.Role).filter(models.Role.code == "ASSET_DOC_MGR").first()
        if not doc_role:
            doc_role = models.Role(
                name="Asset Doc Manager",
                code="ASSET_DOC_MGR",
                scope="company",
                company_id=1,
            )
            db.add(doc_role)
            db.flush()

        for perm_key in ("assets.documents.view", "assets.documents.upload", "assets.documents.delete"):
            perm = db.query(models.Permission).filter(models.Permission.permission_code == perm_key).first()
            assert perm is not None, f"Missing permission {perm_key}"
            exists = db.query(models.RolePermission).filter_by(role_id=doc_role.id, permission_id=perm.id).first()
            if not exists:
                db.add(models.RolePermission(role_id=doc_role.id, permission_id=perm.id))

        mgr = db.query(models.User).filter(models.User.username == "doc_mgr").first()
        if not mgr:
            mgr = models.User(
                id=101,
                username="doc_mgr",
                hashed_password=auth.get_password_hash("mgr123"),
                company_id=1,
                role="Manager",
                is_active=True,
            )
            db.add(mgr)
            db.flush()

        ur = db.query(models.UserRole).filter_by(user_id=mgr.id, role_id=doc_role.id, company_id=1).first()
        if not ur:
            db.add(models.UserRole(user_id=mgr.id, role_id=doc_role.id, company_id=1))

        v_type = db.query(AssetType).filter_by(code="VEHICLE").first()
        v_type_id = v_type.id
        db.commit()
    finally:
        db.close()

    admin_headers = {"Authorization": f"Bearer {get_token(client, 'admin', 'admin123')}", "X-Company-Id": "1"}
    create_asset_resp = client.post(
        "/api/v1/assets",
        headers=admin_headers,
        json={"asset_type_id": v_type_id, "asset_code": "TN-38-BZ-9001", "name": "Camera Doc Test Truck"},
    )
    assert create_asset_resp.status_code == 201, create_asset_resp.text
    asset_id = create_asset_resp.json()["id"]

    mgr_headers = {"Authorization": f"Bearer {get_token(client, 'doc_mgr', 'mgr123')}", "X-Company-Id": "1"}
    viewer_headers = {"Authorization": f"Bearer {get_token(client, 'viewer', 'view123')}", "X-Company-Id": "1"}
    other_comp_headers = {"Authorization": f"Bearer {get_token(client, 'admin', 'admin123')}", "X-Company-Id": "2"}

    # Upload camera photo without requirement_id and with generic octet-stream MIME
    jpeg_bytes = b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xff\xd9"
    up_res = client.post(
        f"/api/v1/assets/{asset_id}/documents",
        headers=mgr_headers,
        data={"title": "RC Photo", "document_category": "RC"},
        files={"file": ("camera_rc.jpg", io.BytesIO(jpeg_bytes), "application/octet-stream")},
    )
    assert up_res.status_code in (200, 201), up_res.text

    # Visible in documents list for Manager and ReadOnly viewer
    list_res = client.get(f"/api/v1/assets/{asset_id}/documents", headers=mgr_headers)
    assert list_res.status_code == 200, list_res.text
    docs = list_res.json()
    assert len(docs) == 1
    doc = docs[0]
    doc_id = doc["id"]
    assert doc["title"] == "RC Photo"
    assert doc["file_name"] == "camera_rc.jpg"
    assert doc["requirement_id"] is None
    assert doc["mime_type"] == "image/jpeg"

    viewer_list = client.get(f"/api/v1/assets/{asset_id}/documents", headers=viewer_headers)
    assert viewer_list.status_code == 200
    assert len(viewer_list.json()) == 1

    # Inline view & attachment download preserve bytes and inferred MIME type
    view_dl = client.get(f"/api/v1/assets/{asset_id}/documents/{doc_id}/download", headers=viewer_headers)
    assert view_dl.status_code == 200
    assert view_dl.headers["content-type"].startswith("image/jpeg")
    assert view_dl.content == jpeg_bytes

    attach_dl = client.get(
        f"/api/v1/assets/{asset_id}/documents/{doc_id}/download?download=true",
        headers=mgr_headers,
    )
    assert attach_dl.status_code == 200
    assert "attachment" in attach_dl.headers.get("content-disposition", "").lower()
    assert attach_dl.content == jpeg_bytes

    # Cross-company isolation returns 404
    assert client.get(f"/api/v1/assets/{asset_id}/documents", headers=other_comp_headers).status_code == 404
    assert client.get(f"/api/v1/assets/{asset_id}/documents/{doc_id}/download", headers=other_comp_headers).status_code == 404

    # ReadOnly user blocked from upload & delete
    assert (
        client.post(
            f"/api/v1/assets/{asset_id}/documents",
            headers=viewer_headers,
            data={"title": "Blocked", "document_category": "General"},
            files={"file": ("hack.pdf", io.BytesIO(b"%PDF-1.4\n%%EOF"), "application/pdf")},
        ).status_code
        == 403
    )
    assert client.delete(f"/api/v1/assets/{asset_id}/documents/{doc_id}", headers=viewer_headers).status_code == 403

    # Manager soft-deletes document and verifies disappearance + DB retention
    del_res = client.delete(f"/api/v1/assets/{asset_id}/documents/{doc_id}", headers=mgr_headers)
    assert del_res.status_code == 200, del_res.text
    assert client.get(f"/api/v1/assets/{asset_id}/documents", headers=mgr_headers).json() == []
    assert client.get(f"/api/v1/assets/{asset_id}/documents/{doc_id}/download", headers=mgr_headers).status_code == 404

    db = TestingSessionLocal()
    try:
        from models_assets import UniversalAssetDocument
        row = db.query(UniversalAssetDocument).filter_by(id=doc_id).first()
        assert row is not None
        assert row.is_active is False
    finally:
        db.close()

