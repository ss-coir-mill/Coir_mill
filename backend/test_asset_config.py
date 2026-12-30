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
    """Seed out-of-the-box templates across all 12 asset categories."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    resp = client.post("/api/v1/asset-config/seed-templates", headers=headers)
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert data["status"] == "success"
    assert len(data["seeded_categories"]) == 12
    assert "Logistics & Transport Vehicles" in data["seeded_categories"]
    assert "Factory & Manufacturing Machinery" in data["seeded_categories"]
    assert "Safety, Fire & Security Equipment" in data["seeded_categories"]
    assert "Material Handling & Storage Equipment" in data["seeded_categories"]
    assert "Laboratory & Quality Control Equipment" in data["seeded_categories"]
    assert "Water, Waste & Environmental Equipment" in data["seeded_categories"]


def test_02_list_asset_types(client):
    """List seeded asset types."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    resp = client.get("/api/v1/asset-config/types", headers=headers)
    assert resp.status_code == 200
    types = resp.json()
    assert len(types) >= 12
    codes = {t["code"] for t in types}
    expected_12 = {
        "VEHICLE", "MACHINERY", "ELECTRICAL", "ELECTRONIC", "PIPELINE",
        "REAL_ESTATE", "AGRICULTURE", "FURNITURE_FIXTURES",
        "SAFETY", "MATERIAL_HANDLING", "LAB_QC", "ENVIRONMENTAL"
    }
    assert expected_12.issubset(codes)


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


def test_08_lookup_library_and_field_builder(client):
    """Test lookup library querying, attaching from lookup, visibility toggling, and reordering."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # 1. Query Central Lookup Library
    lookup_resp = client.get("/api/v1/asset-config/lookup-library", headers=headers)
    assert lookup_resp.status_code == 200
    lookup_fields = lookup_resp.json()
    assert len(lookup_fields) >= 20
    field_codes = [f["field_code"] for f in lookup_fields]
    assert "common_asset_tag" in field_codes
    assert "elec_cpu_model" in field_codes

    # 2. Filter Lookup Library by Category
    elec_resp = client.get("/api/v1/asset-config/lookup-library?category=Electronics,%20IT%20%26%20Surveillance", headers=headers)
    assert elec_resp.status_code == 200
    elec_fields = elec_resp.json()
    assert any(f["field_code"] == "elec_cpu_model" for f in elec_fields)

    # 3. Attach a lookup field to an asset type (e.g. VEHICLE)
    types = client.get("/api/v1/asset-config/types", headers=headers).json()
    vehicle_type = next(t for t in types if t["code"] == "VEHICLE")
    tag_field = next(f for f in lookup_fields if f["field_code"] == "common_asset_tag")

    add_resp = client.post(
        f"/api/v1/asset-config/types/{vehicle_type['id']}/add-from-lookup",
        headers=headers,
        json={"lookup_field_id": tag_field["id"], "is_required": True, "custom_label": "Vehicle QR Tag"}
    )
    assert add_resp.status_code == 200
    attached = add_resp.json()
    assert attached["field_code"] == "common_asset_tag"
    assert attached["field_name"] == "Vehicle QR Tag"
    assert attached["is_required"] is True

    # 4. Toggle Visibility
    toggle_resp = client.put(f"/api/v1/asset-config/fields/{attached['id']}/toggle-visibility", headers=headers)
    assert toggle_resp.status_code == 200
    assert toggle_resp.json()["is_active"] is False

    # Toggle back to active
    toggle_resp2 = client.put(f"/api/v1/asset-config/fields/{attached['id']}/toggle-visibility", headers=headers)
    assert toggle_resp2.status_code == 200
    assert toggle_resp2.json()["is_active"] is True

    # 5. Bulk Reorder
    reorder_resp = client.put(
        "/api/v1/asset-config/fields/reorder",
        headers=headers,
        json={"items": [{"field_id": attached["id"], "sort_order": 99}]}
    )
    assert reorder_resp.status_code == 200
    assert reorder_resp.json()["updated_count"] >= 1

    # 6. Restore Defaults
    restore_resp = client.post(f"/api/v1/asset-config/types/{vehicle_type['id']}/restore-defaults", headers=headers)
    assert restore_resp.status_code == 200
    assert restore_resp.json()["status"] == "success"


def test_08_edit_form_schema_with_version_id_excludes_maintenance_and_core_fields(client):
    """Edit Asset loads schema?version_id=N; it must never leak maintenance_specs/core_specs fields."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    unified_resp = client.post(
        "/api/v1/asset-config/categories/unified-create",
        headers=headers,
        json={
            "name": "Edit Schema Filter Boiler",
            "code": "EDIT_FILTER_BOILER",
            "category": "Machinery",
            "icon": "precision_manufacturing",
            "scope": "company",
            "is_maintenance_enabled": True,
            "show_core_specifications": True,
            "fields": [
                {
                    "field_name": "Rated Pressure",
                    "field_code": "rated_pressure",
                    "field_type": "text",
                    "is_required": False,
                    "sort_order": 1,
                }
            ],
            "maintenance_fields": [
                {
                    "field_name": "Service Odometer",
                    "field_code": "service_odometer",
                    "field_type": "number",
                    "is_required": False,
                    "sort_order": 1,
                }
            ],
        },
    )
    assert unified_resp.status_code in (200, 201), unified_resp.text
    created = unified_resp.json()
    type_id = created["id"]
    version_id = created["version_id"]
    assert version_id is not None

    # Fetch Edit-mode versioned schema
    schema_resp = client.get(
        f"/api/v1/asset-config/types/{type_id}/schema?version_id={version_id}",
        headers=headers,
    )
    assert schema_resp.status_code == 200, schema_resp.text
    schema = schema_resp.json()

    sec_codes = [s["section"]["section_code"] for s in schema["sections"]]
    assert "maintenance_specs" not in sec_codes
    assert "core_specs" not in sec_codes

    all_field_codes = [
        f["field_code"]
        for s in schema["sections"]
        for f in s["fields"]
    ] + [f["field_code"] for f in schema["unsectioned_fields"]]
    assert "rated_pressure" in all_field_codes
    assert "service_odometer" not in all_field_codes


def test_09_date_field_and_document_expiry_flag_roundtrip(client):
    """Verify expiry-date flags on default/core date fields, custom date fields, and document rules."""
    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    # 1. Create a suggestion date field with is_expiry_date=True in Central Lookup Library
    create_lookup_resp = client.post(
        "/api/v1/asset-config/lookup-library",
        headers=headers,
        json={
            "field_name": "Calibration Valid Till",
            "display_label": "Calibration Valid Till",
            "field_code": "calibration_valid_till",
            "category": "Laboratory & Quality Control Equipment",
            "data_type": "date",
            "input_control": "text",
            "is_required_by_default": False,
            "is_expiry_date": True,
            "source": "suggestion",
        },
    )
    assert create_lookup_resp.status_code == 201, create_lookup_resp.text
    lookup_data = create_lookup_resp.json()
    assert lookup_data["is_expiry_date"] is True

    # 2. Fetch Core purchase_date lookup field and toggle is_expiry_date=True via PUT
    lib_resp = client.get(
        "/api/v1/asset-config/lookup-library?category=Core&include_core=true",
        headers=headers,
    )
    assert lib_resp.status_code == 200, lib_resp.text
    core_items = lib_resp.json()
    purchase_date_row = next(
        (item for item in core_items if item["field_code"] == "purchase_date"),
        None,
    )
    assert purchase_date_row is not None

    upd_core_resp = client.put(
        f"/api/v1/asset-config/lookup-library/{purchase_date_row['id']}",
        headers=headers,
        json={
            "display_label": purchase_date_row["display_label"],
            "is_expiry_date": True,
        },
    )
    assert upd_core_resp.status_code == 200, upd_core_resp.text
    assert upd_core_resp.json()["is_expiry_date"] is True

    defaults_resp = client.get("/api/v1/asset-config/core-fields/defaults", headers=headers)
    assert defaults_resp.status_code == 200, defaults_resp.text
    def_purchase = next(
        cf for cf in defaults_resp.json()["core_fields"] if cf["field_code"] == "purchase_date"
    )
    assert def_purchase["is_expiry_date"] is True

    # 3. Unified create with expiry date options on core, asset, maint fields & docs
    unified_resp = client.post(
        "/api/v1/asset-config/categories/unified-create",
        headers=headers,
        json={
            "name": "Expiry Tracked Generator",
            "code": "EXPIRY_GEN_01",
            "category": "Electrical",
            "icon": "bolt",
            "scope": "company",
            "is_maintenance_enabled": True,
            "show_core_specifications": True,
            "core_fields": [
                {
                    "field_name": "Purchase / Acquisition Date",
                    "field_code": "purchase_date",
                    "field_type": "date",
                    "is_required": False,
                    "is_expiry_date": True,
                    "sort_order": 0,
                }
            ],
            "fields": [
                {
                    "field_name": "Warranty End Date",
                    "field_code": "warranty_end_date",
                    "field_type": "date",
                    "is_required": True,
                    "is_expiry_date": True,
                    "sort_order": 1,
                },
                {
                    "field_name": "Commissioned Date",
                    "field_code": "commissioned_date",
                    "field_type": "date",
                    "is_required": False,
                    "is_expiry_date": False,
                    "sort_order": 2,
                },
            ],
            "document_requirements": [
                {
                    "document_name": "CEIG Safety Certificate",
                    "document_code": "ceig_cert",
                    "is_required": True,
                    "allow_multiple": False,
                    "track_expiry": True,
                    "sort_order": 0,
                },
                {
                    "document_name": "Vendor Manual",
                    "document_code": "vendor_manual",
                    "is_required": False,
                    "allow_multiple": False,
                    "track_expiry": False,
                    "sort_order": 1,
                },
            ],
            "maintenance_fields": [
                {
                    "field_name": "Next Overhaul Due",
                    "field_code": "next_overhaul_due",
                    "field_type": "date",
                    "is_required": False,
                    "is_expiry_date": True,
                    "sort_order": 0,
                }
            ],
            "maintenance_document_requirements": [
                {
                    "document_name": "Load Bank Certificate",
                    "document_code": "load_bank_cert",
                    "is_required": False,
                    "allow_multiple": False,
                    "track_expiry": True,
                    "sort_order": 0,
                }
            ],
        },
    )
    assert unified_resp.status_code in (200, 201), unified_resp.text
    created = unified_resp.json()
    type_id = created["id"]
    v1_id = created["version_id"]

    # 4. Verify full-config returns all expiry flags accurately
    fc_resp = client.get(f"/api/v1/asset-config/types/{type_id}/full-config", headers=headers)
    assert fc_resp.status_code == 200, fc_resp.text
    fc = fc_resp.json()
    fc_core = {c["field_code"]: c for c in fc["core_fields"]}
    fc_fields = {f["field_code"]: f for f in fc["asset_fields"]}
    fc_maint = {m["field_code"]: m for m in fc["maintenance_fields"]}
    fc_docs = {d["document_code"]: d for d in fc["asset_document_requirements"]}
    fc_mdocs = {d["document_code"]: d for d in fc["maintenance_document_requirements"]}

    assert fc_core["purchase_date"]["is_expiry_date"] is True
    assert fc_fields["warranty_end_date"]["is_expiry_date"] is True
    assert fc_fields["commissioned_date"]["is_expiry_date"] is False
    assert fc_maint["next_overhaul_due"]["is_expiry_date"] is True
    assert fc_docs["ceig_cert"]["track_expiry"] is True
    assert fc_docs["vendor_manual"]["track_expiry"] is False
    assert fc_mdocs["load_bank_cert"]["track_expiry"] is True

    # 5. Verify both live and snapshot schemas expose is_expiry_date
    for url in (
        f"/api/v1/asset-config/types/{type_id}/schema",
        f"/api/v1/asset-config/types/{type_id}/schema?version_id={v1_id}",
    ):
        s_resp = client.get(url, headers=headers)
        assert s_resp.status_code == 200, s_resp.text
        s_data = s_resp.json()
        s_core = {c["field_code"]: c for c in s_data["asset_type"]["core_fields"]}
        s_fields = {
            f["field_code"]: f
            for sec in s_data["sections"]
            for f in sec["fields"]
        }
        assert s_core["purchase_date"]["is_expiry_date"] is True
        assert s_fields["warranty_end_date"]["is_expiry_date"] is True
        assert s_fields["commissioned_date"]["is_expiry_date"] is False

    # Reset purchase_date lookup back to False so shared state remains clean
    reset_resp = client.put(
        f"/api/v1/asset-config/lookup-library/{purchase_date_row['id']}",
        headers=headers,
        json={
            "display_label": purchase_date_row["display_label"],
            "is_expiry_date": False,
        },
    )
    assert reset_resp.status_code == 200


def test_10_dashboard_expiry_notifications_milestones(client):
    """
    Verify /api/v1/asset-reports/expiry-notifications detects Documents and Default/Custom/Maintenance
    date fields across 1 month, 15d, 7d, 3d, 2d, 1d, expiry day, and expired milestones.
    """
    import json
    from datetime import datetime, timedelta
    from models_assets import (
        AssetDocumentRequirement,
        AssetFieldValue,
        AssetMaintenanceRecord,
        UniversalAssetDocument,
    )

    token = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "1"}

    db = TestingSessionLocal()
    try:
        ref_date = datetime(2026, 12, 6, 12, 0, 0)

        atype = AssetType(
            name="Dashboard Expiry Rig",
            code="DASH_EXP_RIG",
            category="Machinery",
            scope="company",
            company_id=1,
            is_active=True,
        )
        db.add(atype)
        db.flush()

        sec = AssetSection(
            asset_type_id=atype.id,
            name="General",
            section_code="general_dash_exp",
            scope="organization",
            sort_order=1,
            is_active=True,
        )
        db.add(sec)
        db.flush()

        core_purchase_def = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Purchase / Acquisition Date",
            field_code="purchase_date",
            field_type="date",
            scope="organization",
            target="core",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_1d = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Warranty Expiry",
            field_code="warranty_expiry",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_2d = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Calibration Expiry",
            field_code="calibration_expiry",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_3d = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Annual Permit Date",
            field_code="annual_permit_date",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        custom_7d = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Safety Check Due",
            field_code="safety_check_due",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        ignored_date = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Installed Date",
            field_code="installed_date",
            field_type="date",
            scope="organization",
            target="asset",
            validation_rules=None,
            is_active=True,
        )
        maint_expired = AssetFieldDefinition(
            asset_type_id=atype.id,
            section_id=sec.id,
            field_name="Filter Replace Expiry",
            field_code="filter_replace_expiry",
            field_type="date",
            scope="organization",
            target="maintenance",
            validation_rules=json.dumps({"is_expiry_date": True}),
            is_active=True,
        )
        db.add_all([
            core_purchase_def,
            custom_1d,
            custom_2d,
            custom_3d,
            custom_7d,
            ignored_date,
            maint_expired,
        ])
        db.flush()

        req_tracked = AssetDocumentRequirement(
            asset_type_id=atype.id,
            document_name="Insurance Certificate",
            document_code="dash_insurance",
            track_expiry=True,
            target="asset",
            is_active=True,
        )
        req_untracked = AssetDocumentRequirement(
            asset_type_id=atype.id,
            document_name="Brochure Copy",
            document_code="dash_brochure",
            track_expiry=False,
            target="asset",
            is_active=True,
        )
        db.add_all([req_tracked, req_untracked])
        db.flush()

        asset = UniversalAsset(
            company_id=1,
            asset_type_id=atype.id,
            asset_code="DASH-RIG-01",
            name="Steam Boiler Unit",
            status="Active",
            purchase_date=ref_date,  # 0 days -> expiry_day
            purchase_cost=50000.0,
            is_active=True,
        )
        db.add(asset)
        db.flush()

        db.add_all([
            AssetFieldValue(asset_id=asset.id, field_def_id=custom_1d.id, value_date=ref_date + timedelta(days=1)),
            AssetFieldValue(asset_id=asset.id, field_def_id=custom_2d.id, value_date=ref_date + timedelta(days=2)),
            AssetFieldValue(asset_id=asset.id, field_def_id=custom_3d.id, value_date=ref_date + timedelta(days=3)),
            AssetFieldValue(asset_id=asset.id, field_def_id=custom_7d.id, value_date=ref_date + timedelta(days=7)),
            AssetFieldValue(asset_id=asset.id, field_def_id=ignored_date.id, value_date=ref_date + timedelta(days=1)),
        ])

        db.add(
            AssetMaintenanceRecord(
                company_id=1,
                asset_id=asset.id,
                maintenance_code="MNT-EXP-01",
                maintenance_type="Preventive",
                maintenance_date=ref_date - timedelta(days=10),
                status="Completed",
                custom_fields_json=json.dumps({
                    "filter_replace_expiry": (ref_date - timedelta(days=2)).strftime("%Y-%m-%d"),
                }),
            )
        )

        db.add_all([
            UniversalAssetDocument(
                company_id=1,
                asset_id=asset.id,
                requirement_id=req_tracked.id,
                document_category="Insurance",
                title="Insurance 15 Days",
                file_name="i15.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=15),
                is_current_version=True,
                is_active=True,
            ),
            UniversalAssetDocument(
                company_id=1,
                asset_id=asset.id,
                requirement_id=req_tracked.id,
                document_category="Insurance",
                title="Insurance 1 Month",
                file_name="i30.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=30),
                is_current_version=True,
                is_active=True,
            ),
            UniversalAssetDocument(
                company_id=1,
                asset_id=asset.id,
                requirement_id=req_tracked.id,
                document_category="Insurance",
                title="Insurance 45 Days",
                file_name="i45.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=45),
                is_current_version=True,
                is_active=True,
            ),
            UniversalAssetDocument(
                company_id=1,
                asset_id=asset.id,
                requirement_id=req_untracked.id,
                document_category="Brochure",
                title="Ignored Brochure",
                file_name="b.pdf",
                file_size=100,
                mime_type="application/pdf",
                expiry_date=ref_date + timedelta(days=1),
                is_current_version=True,
                is_active=True,
            ),
        ])
        db.commit()
    finally:
        db.close()

    resp = client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06&max_days_ahead=31",
        headers=headers,
    )
    assert resp.status_code == 200, resp.text
    data = resp.json()

    counts = data["milestone_counts"]
    assert counts["expired"] >= 1
    assert counts["expiry_day"] >= 1
    assert counts["1_day"] >= 1
    assert counts["2_days"] >= 1
    assert counts["3_days"] >= 1
    assert counts["7_days"] >= 1
    assert counts["15_days"] >= 1
    assert counts["1_month"] >= 1

    titles = [it["title"] for it in data["items"]]
    assert "Installed Date" not in titles
    assert "Brochure Copy" not in titles
    assert "Ignored Brochure" not in titles
    assert "Purchase / Acquisition Date" in titles
    assert "Warranty Expiry" in titles
    assert "Filter Replace Expiry" in titles

    f_resp = client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06&milestone=3_days",
        headers=headers,
    )
    assert f_resp.status_code == 200
    f_items = f_resp.json()["items"]
    assert any(it["title"] == "Annual Permit Date" and it["milestone_label"] == "3 Days Before Expiry" and it["is_exact_milestone"] is True for it in f_items)


def test_11_permission_registry_includes_recent_feature_permissions(client):
    """
    Verify Role Permission registry syncs new Asset Config / Expiry Notification / Payroll permissions
    and grants / denies /expiry-notifications cleanly for explicit role assignments.
    """
    import permission_registry
    from rbac import invalidate_permissions_cache

    expected_codes = {
        "assets.expiry_notifications.view",
        "assets.overview.view",
        "assets.reminders.view",
        "assets.reports.export",
        "assets.registry.view_details",
        "assets.maintenance.delete",
        "assets.config.create",
        "assets.config.status",
        "assets.config.delete",
        "assets.lookup.view",
        "assets.lookup.create",
        "assets.lookup.edit",
        "assets.lookup.status",
        "hr.payroll.delete",
        "hr.payroll.clear",
    }
    master_codes = [p.code for p in permission_registry.MASTER_PERMISSIONS]
    assert len(master_codes) == len(set(master_codes)), "Duplicate permission codes in MASTER_PERMISSIONS"
    assert expected_codes.issubset(set(master_codes))
    assert expected_codes.issubset(set(permission_registry.ROLE_PRESETS["super_admin"]["permissions"]))
    assert expected_codes.issubset(set(permission_registry.ROLE_PRESETS["admin"]["permissions"]))
    assert "assets.expiry_notifications.view" in permission_registry.ROLE_PRESETS["read_only"]["permissions"]

    db = TestingSessionLocal()
    try:
        res1 = permission_registry.sync_permissions(db)
        assert res1["active_total"] == len(master_codes)
        res2 = permission_registry.sync_permissions(db)
        assert res2["inserted"] == 0

        # Create one company user WITH assets.expiry_notifications.view and one WITHOUT
        expiry_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "assets.expiry_notifications.view"
        ).first()
        hr_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "hr.attendance.view"
        ).first()
        assert expiry_perm is not None and hr_perm is not None

        role_expiry = models.Role(
            name="ExpiryAlertRole",
            code="EXPIRY_ALERT_ROLE",
            description="Expiry Viewer",
            scope="company",
        )
        role_hr_only = models.Role(
            name="HrOnlyRole",
            code="HR_ONLY_ROLE",
            description="HR Only",
            scope="company",
        )
        db.add_all([role_expiry, role_hr_only])
        db.flush()

        db.add(models.RolePermission(role_name=role_expiry.name, role_id=role_expiry.id, permission_id=expiry_perm.id))
        db.add(models.RolePermission(role_name=role_hr_only.name, role_id=role_hr_only.id, permission_id=hr_perm.id))

        u_allow = models.User(
            username="expiry_user",
            hashed_password=auth.get_password_hash("pass123"),
            role="User",
            company_id=1,
            is_active=True,
        )
        u_deny = models.User(
            username="hr_only_user",
            hashed_password=auth.get_password_hash("pass123"),
            role="User",
            company_id=1,
            is_active=True,
        )
        db.add_all([u_allow, u_deny])
        db.flush()

        db.add(models.UserRole(user_id=u_allow.id, role_id=role_expiry.id, company_id=1, is_active=True))
        db.add(models.UserRole(user_id=u_deny.id, role_id=role_hr_only.id, company_id=1, is_active=True))
        db.commit()
    finally:
        db.close()

    invalidate_permissions_cache()

    tok_allow = get_token(client, "expiry_user", "pass123")
    tok_deny = get_token(client, "hr_only_user", "pass123")

    r_allow = client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_allow}", "X-Company-Id": "1"},
    )
    assert r_allow.status_code == 200, r_allow.text

    r_deny = client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_deny}", "X-Company-Id": "1"},
    )
    assert r_deny.status_code == 403, r_deny.text


def test_12_user_permission_overrides_isolate_single_user(client):
    """
    Verify 'User with Role' per-user overrides grant/revoke permissions ONLY for that user,
    leaving the shared Role and other users with the same Role untouched.
    """
    db = TestingSessionLocal()
    try:
        expiry_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "assets.expiry_notifications.view"
        ).first()
        hr_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "hr.attendance.view"
        ).first()
        assert expiry_perm is not None and hr_perm is not None

        shared_role = models.Role(
            name="SharedFloorOperator",
            code="SHARED_FLOOR_OPERATOR",
            description="Shared operator role",
            scope="company",
        )
        db.add(shared_role)
        db.flush()

        db.add(models.RolePermission(role_name=shared_role.name, role_id=shared_role.id, permission_id=hr_perm.id))

        user_a = models.User(
            username="operator_a",
            hashed_password=auth.get_password_hash("pass123"),
            role="SharedFloorOperator",
            company_id=1,
            is_active=True,
        )
        user_b = models.User(
            username="operator_b",
            hashed_password=auth.get_password_hash("pass123"),
            role="SharedFloorOperator",
            company_id=1,
            is_active=True,
        )
        db.add_all([user_a, user_b])
        db.flush()

        db.add(models.UserRole(user_id=user_a.id, role_id=shared_role.id, company_id=1, is_active=True))
        db.add(models.UserRole(user_id=user_b.id, role_id=shared_role.id, company_id=1, is_active=True))
        db.commit()
        user_a_id, user_b_id, role_id = user_a.id, user_b.id, shared_role.id
        expiry_perm_id, hr_perm_id = expiry_perm.id, hr_perm.id
    finally:
        db.close()

    tok_admin = get_token(client, "admin", "admin123")
    tok_a = get_token(client, "operator_a", "pass123")
    tok_b = get_token(client, "operator_b", "pass123")

    # Baseline: neither user_a nor user_b has assets.expiry_notifications.view
    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_a}", "X-Company-Id": "1"},
    ).status_code == 403
    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_b}", "X-Company-Id": "1"},
    ).status_code == 403

    # Grant assets.expiry_notifications.view ONLY to operator_a via per-user override endpoint
    upd = client.put(
        f"/roles/users/{user_a_id}/permissions?company_id=1",
        json={"permission_ids": [hr_perm_id, expiry_perm_id], "company_id": 1},
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    assert upd.status_code == 200, upd.text
    upd_json = upd.json()
    assert expiry_perm_id in upd_json["granted_override_ids"]
    assert upd_json["revoked_override_ids"] == []

    # Shared role remains unchanged (only hr_perm_id)
    role_perms_resp = client.get(
        f"/roles/{role_id}/permissions",
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    assert role_perms_resp.status_code == 200, role_perms_resp.text
    assert [p["id"] for p in role_perms_resp.json()] == [hr_perm_id]

    # Inspect per-user config endpoints
    cfg_a = client.get(
        f"/roles/users/{user_a_id}/permissions?company_id=1",
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    assert cfg_a.status_code == 200, cfg_a.text
    assert cfg_a.json()["has_custom_overrides"] is True
    assert expiry_perm_id in cfg_a.json()["effective_permission_ids"]

    cfg_b = client.get(
        f"/roles/users/{user_b_id}/permissions?company_id=1",
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    assert cfg_b.status_code == 200, cfg_b.text
    assert cfg_b.json()["has_custom_overrides"] is False
    assert expiry_perm_id not in cfg_b.json()["effective_permission_ids"]

    # Runtime RBAC enforcement: ONLY operator_a gains access; operator_b stays denied!
    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_a}", "X-Company-Id": "1"},
    ).status_code == 200
    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_b}", "X-Company-Id": "1"},
    ).status_code == 403

    # Also test explicit revocation: grant expiry_perm to shared role, revoke ONLY for operator_a
    client.put(
        f"/roles/{role_id}/permissions",
        json={"permission_ids": [hr_perm_id, expiry_perm_id]},
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    rev = client.put(
        f"/roles/users/{user_a_id}/permissions?company_id=1",
        json={"permission_ids": [hr_perm_id], "company_id": 1},
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    assert rev.status_code == 200, rev.text
    assert expiry_perm_id in rev.json()["revoked_override_ids"]

    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_a}", "X-Company-Id": "1"},
    ).status_code == 403
    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_b}", "X-Company-Id": "1"},
    ).status_code == 200

    # Reset operator_a back to Role default -> regains expiry_perm from shared_role
    rst = client.delete(
        f"/roles/users/{user_a_id}/permissions?company_id=1&clear_all=true",
        headers={"Authorization": f"Bearer {tok_admin}"},
    )
    assert rst.status_code == 200, rst.text
    assert client.get(
        "/api/v1/asset-reports/expiry-notifications?reference_date=2026-12-06",
        headers={"Authorization": f"Bearer {tok_a}", "X-Company-Id": "1"},
    ).status_code == 200


def test_13_unified_category_edit_preserves_fields_and_avoids_false_duplicate(client):
    """Unified category edit should allow saving existing name/fields and still block true duplicates."""
    tok_admin = get_token(client, "admin", "admin123")
    headers = {"Authorization": f"Bearer {tok_admin}", "X-Company-Id": "1"}

    create_payload = {
        "name": "Edit Regression Category",
        "code": "EDIT_REG_CAT",
        "category": "Vehicle",
        "icon": "directions_car",
        "scope": "organization",
        "show_core_specifications": True,
        "core_fields": [
            {"field_name": "Asset Code / Registration No", "field_code": "asset_code", "field_type": "text", "is_required": True, "is_locked": True},
            {"field_name": "Asset Name / Title", "field_code": "name", "field_type": "text", "is_required": True, "is_locked": True},
            {"field_name": "Notes / Remarks", "field_code": "notes", "field_type": "textarea", "is_required": False},
        ],
        "fields": [
            {"field_name": "Asset Picture", "field_code": "asset_picture", "field_type": "asset_picture", "is_required": False, "sort_order": 0},
            {"field_name": "Fuel Type", "field_code": "fuel_type", "field_type": "text", "is_required": False, "sort_order": 1},
        ],
        "document_requirements": [],
        "is_maintenance_enabled": True,
        "maintenance_fields": [
            {"field_name": "Maintenance Date", "field_code": "maintenance_date", "field_type": "date", "is_required": True, "sort_order": 0},
        ],
        "maintenance_document_requirements": [],
    }
    create_resp = client.post("/api/v1/asset-config/types/unified", json=create_payload, headers=headers)
    assert create_resp.status_code == 201, create_resp.text
    type_id = create_resp.json()["id"]

    # Roundtrip via full-config and save edit with updated field unit/required flag
    full_resp = client.get(f"/api/v1/asset-config/types/{type_id}/full-config", headers=headers)
    assert full_resp.status_code == 200, full_resp.text
    full_data = full_resp.json()

    update_payload = {
        "name": "Edit Regression Category",
        "code": "EDIT_REG_CAT",
        "category": "Vehicle",
        "icon": "directions_car",
        "description": "Updated description",
        "scope": "organization",
        "show_core_specifications": True,
        "core_fields": full_data["core_fields"],
        "fields": [
            {
                "field_name": f["field_name"],
                "field_code": f["field_code"],
                "field_type": f["field_type"],
                "unit": "Liters" if f["field_code"] == "fuel_type" else f.get("unit"),
                "is_required": True if f["field_code"] == "fuel_type" else f.get("is_required", False),
                "sort_order": f.get("sort_order", 0),
            }
            for f in full_data["asset_fields"]
        ],
        "document_requirements": full_data["asset_document_requirements"],
        "is_maintenance_enabled": True,
        "maintenance_fields": full_data["maintenance_fields"],
        "maintenance_document_requirements": full_data["maintenance_document_requirements"],
    }
    upd_resp = client.put(f"/api/v1/asset-config/categories/{type_id}/unified-update", json=update_payload, headers=headers)
    assert upd_resp.status_code == 200, upd_resp.text
    assert upd_resp.json()["current_version"] == 2

    # True duplicate field inside payload.fields should still return 400
    dup_payload = dict(update_payload)
    dup_payload["fields"] = list(update_payload["fields"]) + [
        {"field_name": "Asset Picture", "field_code": "asset_picture", "field_type": "asset_picture", "is_required": False, "sort_order": 2}
    ]
    dup_resp = client.put(f"/api/v1/asset-config/categories/{type_id}/unified-update", json=dup_payload, headers=headers)
    assert dup_resp.status_code == 400
    assert "duplicate" in dup_resp.json()["detail"].lower()
