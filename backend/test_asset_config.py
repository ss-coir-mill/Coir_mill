"""
Automated Unit & Integration Tests for Asset Configuration Router (Phase 4).
SS Coir Account Manager.

Tests:
1. Seeding industry templates (VEHICLE, MACHINERY, ELECTRICAL, IT_ASSET)
2. Querying Asset Types (System + Company scope)
3. Managing Sections (Option C Configurable Sections)
4. Configuring Dynamic Typed Fields (validations, lookups, JSON options)
5. Consolidated Form Schema generation for Flutter DynamicFormRenderer
6. Custom company-scoped asset type creation
7. Soft deactivation preserving historical configuration (DEC-04)
8. RBAC and authorization enforcement

Runs in an isolated SQLite database using FastAPI TestClient.
"""

import os
import sys
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.abspath("backend"))

from database import Base, get_db
import auth
import models
from models_assets import AssetType, AssetSection, AssetFieldDefinition, UniversalAsset
from main import app

from sqlalchemy.pool import StaticPool

# Test SQLite Engine with StaticPool so all connections share the same in-memory DB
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

    # Seed Organization & Company
    org = models.Organization(org_name="SS Test Group", code="SSTG")
    db.add(org)
    db.flush()

    company = models.Company(name="SS Test Coir Mill", code="SSTCM", organization_id=org.organization_id)
    db.add(company)
    db.flush()

    # Seed Admin User (ID 1 is recognized as SuperAdmin)
    admin_user = models.User(
        id=1,
        username="admin",
        hashed_password=auth.get_password_hash("admin123"),
        company_id=company.id,
        role="SuperAdmin",
        is_active=True
    )
    db.add(admin_user)

    # Seed Read-Only User
    viewer_user = models.User(
        id=99,
        username="viewer",
        hashed_password=auth.get_password_hash("view123"),
        company_id=company.id,
        role="ReadOnly",
        is_active=True
    )
    db.add(viewer_user)

    db.commit()
    db.close()

    test_client = TestClient(app)
    yield test_client

    app.dependency_overrides.clear()


def get_token(client, username, password):
    resp = client.post("/auth/token", data={"username": username, "password": password})
    return resp.json()["access_token"]


def test_01_seed_templates(client):
    """Seed out-of-the-box templates (Vehicles, Machinery, Electronics, Pipelines, Real Estate, Agriculture, Electrical, Furniture)."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    resp = client.post("/api/v1/asset-config/seed-templates", headers=headers)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data["status"] == "success"
    assert len(data["seeded_categories"]) == 8
    assert "Logistics & Transport Vehicles" in data["seeded_categories"]
    assert "Factory & Manufacturing Machinery" in data["seeded_categories"]


def test_02_list_asset_types(client):
    """List seeded asset types."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    resp = client.get("/api/v1/asset-config/types", headers=headers)
    assert resp.status_code == 200
    types = resp.json()
    assert len(types) >= 8
    codes = {t["code"] for t in types}
    assert {"VEHICLE", "MACHINERY", "ELECTRICAL", "ELECTRONIC", "PIPELINE", "REAL_ESTATE", "AGRICULTURE", "FURNITURE_FIXTURES"}.issubset(codes)


def test_03_query_sections_and_fields(client):
    """Verify sections and fields configured for Logistics Vehicle."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # Get Vehicle type ID
    types = client.get("/api/v1/asset-config/types", headers=headers).json()
    vehicle_type = next(t for t in types if t["code"] == "VEHICLE")

    # Get sections
    sec_resp = client.get(f"/api/v1/asset-config/types/{vehicle_type['id']}/sections", headers=headers)
    assert sec_resp.status_code == 200
    sections = sec_resp.json()
    assert len(sections) == 3
    section_codes = [s["section_code"] for s in sections]
    assert section_codes == ["VEH_GEN", "VEH_OPS", "VEH_COMP"]

    # Get fields
    field_resp = client.get(f"/api/v1/asset-config/types/{vehicle_type['id']}/fields", headers=headers)
    assert field_resp.status_code == 200
    fields = field_resp.json()
    assert len(fields) >= 8
    field_codes = {f["field_code"] for f in fields}
    assert {"reg_number", "vehicle_type", "odometer_km", "fc_expiry", "insurance_expiry"}.issubset(field_codes)


def test_04_consolidated_form_schema(client):
    """Retrieve full dynamic form schema for single-call Flutter UI rendering."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    types = client.get("/api/v1/asset-config/types", headers=headers).json()
    machinery_type = next(t for t in types if t["code"] == "MACHINERY")

    schema_resp = client.get(f"/api/v1/asset-config/types/{machinery_type['id']}/schema", headers=headers)
    assert schema_resp.status_code == 200
    schema = schema_resp.json()
    assert schema["asset_type"]["code"] == "MACHINERY"
    assert len(schema["sections"]) >= 2

    # Verify section 1 has fields
    sec1 = schema["sections"][0]
    assert sec1["section"]["section_code"] == "MC_ID"
    assert len(sec1["fields"]) >= 3
    sec1_field_names = [f["field_name"] for f in sec1["fields"]]
    assert "Machine Category" in sec1_field_names


def test_05_create_custom_asset_type_and_fields(client):
    """Test creating a company-scoped custom asset type with sections and fields."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # 1. Create Custom Asset Type
    create_type_resp = client.post(
        "/api/v1/asset-config/types",
        headers=headers,
        json={
            "name": "Coir Drying Yard",
            "code": "DRYING_YARD",
            "category": "Land & Building",
            "icon": "landscape",
            "description": "Concrete drying floor for coir pith and fiber.",
            "scope": "company",
            "is_active": True
        }
    )
    assert create_type_resp.status_code == 201
    custom_type = create_type_resp.json()
    type_id = custom_type["id"]

    # 2. Add Section
    sec_resp = client.post(
        f"/api/v1/asset-config/types/{type_id}/sections",
        headers=headers,
        json={
            "name": "Yard Dimensions",
            "section_code": "YARD_DIM",
            "sort_order": 10,
            "is_collapsible": False
        }
    )
    assert sec_resp.status_code == 201
    section_id = sec_resp.json()["id"]

    # 3. Add Custom Dynamic Fields
    f1_resp = client.post(
        f"/api/v1/asset-config/types/{type_id}/fields",
        headers=headers,
        json={
            "section_id": section_id,
            "field_name": "Floor Area (Sq.Ft)",
            "field_code": "floor_area_sqft",
            "field_type": "number",
            "is_required": True,
            "sort_order": 1
        }
    )
    assert f1_resp.status_code == 201

    f2_resp = client.post(
        f"/api/v1/asset-config/types/{type_id}/fields",
        headers=headers,
        json={
            "section_id": section_id,
            "field_name": "Surface Type",
            "field_code": "surface_type",
            "field_type": "dropdown",
            "options_json": '["Concrete Paved", "Tarred", "Clay Floor"]',
            "is_required": False,
            "sort_order": 2
        }
    )
    assert f2_resp.status_code == 201

    # 4. Verify Form Schema
    schema = client.get(f"/api/v1/asset-config/types/{type_id}/schema", headers=headers).json()
    assert len(schema["sections"]) == 1
    assert len(schema["sections"][0]["fields"]) == 2


def test_06_update_and_soft_deactivate_field(client):
    """Test updating field properties and soft deactivation (Decision 04)."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # Find the newly created field
    types = client.get("/api/v1/asset-config/types", headers=headers).json()
    drying_yard = next(t for t in types if t["code"] == "DRYING_YARD")
    fields = client.get(f"/api/v1/asset-config/types/{drying_yard['id']}/fields", headers=headers).json()
    target_field = next(f for f in fields if f["field_code"] == "surface_type")

    # Update sort order & requirement
    update_resp = client.put(
        f"/api/v1/asset-config/fields/{target_field['id']}",
        headers=headers,
        json={"is_required": True, "sort_order": 5}
    )
    assert update_resp.status_code == 200
    assert update_resp.json()["is_required"] is True

    # Soft delete / deactivate
    del_resp = client.delete(f"/api/v1/asset-config/fields/{target_field['id']}", headers=headers)
    assert del_resp.status_code == 200
    assert del_resp.json()["status"] == "deactivated"

    # Verify excluded from active list by default
    active_fields = client.get(f"/api/v1/asset-config/types/{drying_yard['id']}/fields", headers=headers).json()
    assert all(f["field_code"] != "surface_type" for f in active_fields)

    # Verify present when include_inactive=True
    all_fields = client.get(f"/api/v1/asset-config/types/{drying_yard['id']}/fields?include_inactive=true", headers=headers).json()
    deactivated = next(f for f in all_fields if f["field_code"] == "surface_type")
    assert deactivated["is_active"] is False


def test_07_rbac_read_only_mutation_lockout(client):
    """Test that ReadOnly users cannot mutate asset configurations."""
    token = get_token(client, "viewer", "view123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # Can read
    read_resp = client.get("/api/v1/asset-config/types", headers=headers)
    assert read_resp.status_code == 200

    # Cannot create
    create_resp = client.post(
        "/api/v1/asset-config/types",
        headers=headers,
        json={"name": "Hacked Type", "code": "HACK", "category": "General", "scope": "company"}
    )
    assert create_resp.status_code == 403
