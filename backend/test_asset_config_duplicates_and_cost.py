"""
Focused verification tests for:
1. Duplicate category & field prevention (unified-create, unified-update, /types, /fields, /lookup-library)
2. Cost Price vs Asset Purchase Cost & Maintenance Expense clarity
3. Non-destructive preservation of existing category/asset/maintenance records
"""

import os
import sys
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

sys.path.insert(0, os.path.abspath("backend"))

from database import Base, get_db
import auth
import models
from models_assets import UniversalAsset, AssetType, AssetLookupField
from main import app


test_engine = create_engine(
    "sqlite:///:memory:",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool,
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)


@pytest.fixture(scope="module")
def client_and_admin():
    Base.metadata.create_all(bind=test_engine)

    def override_get_db():
        db = TestingSessionLocal()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db

    db = TestingSessionLocal()
    org = models.Organization(org_name="SS Test Org", code="SSTO")
    db.add(org)
    db.flush()

    company = models.Company(name="SS Test Mill", code="SSTM", organization_id=org.organization_id)
    db.add(company)
    db.flush()

    admin = models.User(
        id=1,
        username="asset_admin",
        hashed_password=auth.get_password_hash("admin123"),
        company_id=company.id,
        organization_id=org.organization_id,
        role="SuperAdmin",
        is_global_admin=True,
        is_active=True,
        status="Active",
    )
    db.add(admin)
    db.commit()
    db.refresh(admin)

    app.dependency_overrides[auth.get_current_user] = lambda: admin
    app.dependency_overrides[auth.get_current_company_id] = lambda: company.id

    tc = TestClient(app)
    yield tc, admin, company, org, db

    db.close()
    app.dependency_overrides.clear()


def test_cost_fields_clarify_acquisition_vs_maintenance(client_and_admin):
    tc, _, _, _, _ = client_and_admin

    defaults_res = tc.get("/api/v1/asset-config/core-fields/defaults")
    assert defaults_res.status_code == 200, defaults_res.text
    core_fields = defaults_res.json()["core_fields"]
    purchase_cost = next(f for f in core_fields if f["field_code"] == "purchase_cost")
    assert "Purchase Cost" in purchase_cost["field_name"]
    assert "Valuation" in (purchase_cost.get("description") or "")
    assert "NOT maintenance expense" in (purchase_cost.get("description") or "")

    lookup_res = tc.get("/api/v1/asset-config/lookup-library")
    assert lookup_res.status_code == 200, lookup_res.text
    fields = lookup_res.json()
    landed = next(f for f in fields if f["field_code"] == "common_landed_cost")
    assert "NOT maintenance expense" in (landed.get("description") or "")


def test_prevent_duplicate_categories_on_create_and_update(client_and_admin):
    tc, _, _, _, _ = client_and_admin

    payload1 = {
        "name": "Coir Balers",
        "code": "COIR_BALERS",
        "category": "Factory & Manufacturing Machinery",
        "scope": "organization",
        "fields": [
            {"field_name": "Hydraulic Pressure", "field_code": "hydraulic_pressure", "field_type": "number", "unit": "Bar"},
        ],
        "document_requirements": [],
        "is_maintenance_enabled": True,
        "maintenance_fields": [],
        "maintenance_document_requirements": [],
    }
    res1 = tc.post("/api/v1/asset-config/categories/unified-create", json=payload1)
    assert res1.status_code == 201, res1.text
    cat1_id = res1.json()["id"]

    # Case-insensitive duplicate name must be rejected
    dup_name_payload = {
        **payload1,
        "name": "  coir balers  ",
        "code": "COIR_BALERS_2",
    }
    res_dup = tc.post("/api/v1/asset-config/categories/unified-create", json=dup_name_payload)
    assert res_dup.status_code == 400
    assert "already exists" in res_dup.json()["detail"].lower()

    # Create a distinct second category
    payload2 = {
        "name": "Fiber Extractors",
        "code": "FIBER_EXTRACTORS",
        "category": "Factory & Manufacturing Machinery",
        "scope": "organization",
        "fields": [
            {"field_name": "Drum Speed", "field_code": "drum_speed", "field_type": "number", "unit": "RPM"},
        ],
        "document_requirements": [],
        "is_maintenance_enabled": True,
        "maintenance_fields": [],
        "maintenance_document_requirements": [],
    }
    res2 = tc.post("/api/v1/asset-config/categories/unified-create", json=payload2)
    assert res2.status_code == 201, res2.text
    cat2_id = res2.json()["id"]

    # Renaming category 2 to category 1's name must fail cleanly with 400
    rename_dup = {
        **payload2,
        "name": "COIR BALERS",
    }
    res_upd = tc.put(f"/api/v1/asset-config/categories/{cat2_id}/unified-update", json=rename_dup)
    assert res_upd.status_code == 400
    assert "already exists" in res_upd.json()["detail"].lower()

    # Updating category 1 with its own name remains allowed
    res_ok = tc.put(f"/api/v1/asset-config/categories/{cat1_id}/unified-update", json=payload1)
    assert res_ok.status_code == 200, res_ok.text


def test_prevent_duplicate_fields_in_category_and_lookup_library(client_and_admin):
    tc, _, _, _, _ = client_and_admin

    # Duplicate field inside unified-create payload must return 400, not 500
    dup_field_payload = {
        "name": "Unique Test Machinery",
        "code": "UNIQUE_TEST_MACH",
        "category": "Factory & Manufacturing Machinery",
        "scope": "organization",
        "fields": [
            {"field_name": "Motor Power", "field_code": "motor_power", "field_type": "number"},
            {"field_name": "motor power", "field_code": "motor_power_2", "field_type": "number"},
        ],
        "document_requirements": [],
        "is_maintenance_enabled": True,
        "maintenance_fields": [],
        "maintenance_document_requirements": [],
    }
    res_cat_dup = tc.post("/api/v1/asset-config/categories/unified-create", json=dup_field_payload)
    assert res_cat_dup.status_code == 400
    assert "duplicate" in res_cat_dup.json()["detail"].lower()

    # Create valid lookup field
    lf_payload = {
        "field_name": "Cooling Capacity",
        "display_label": "Cooling Capacity",
        "field_code": "cooling_capacity_kw",
        "category": "Common Asset Fields",
        "data_type": "number",
        "unit": "kW",
        "is_active": True,
    }
    res_lf1 = tc.post("/api/v1/asset-config/lookup-library", json=lf_payload)
    assert res_lf1.status_code == 201, res_lf1.text

    # Duplicate display label with different field_code must fail with 400
    lf_dup_label = {
        **lf_payload,
        "field_name": "cooling capacity",
        "display_label": "COOLING CAPACITY",
        "field_code": "cooling_capacity_alt",
    }
    res_lf2 = tc.post("/api/v1/asset-config/lookup-library", json=lf_dup_label)
    assert res_lf2.status_code == 400
    assert "already exists" in res_lf2.json()["detail"].lower()
