import sys
import os
import json
import datetime
import pytest
from fastapi.testclient import TestClient

from main import app
from database import SessionLocal, get_db
import models
import models_assets
from models_assets import AssetType, UniversalAsset, AssetMaintenanceRecord, AssetFieldDefinition, AssetDocumentRequirement

client = TestClient(app)

def test_full_integrated_lifecycle():
    db = SessionLocal()
    try:
        # Get SuperAdmin user and test company
        user = db.query(models.User).filter(models.User.email == "superadmin@example.com").first()
        if not user:
            user = db.query(models.User).filter(models.User.role == "SuperAdmin").first()
        assert user is not None, "SuperAdmin user not found"

        company = db.query(models.Company).filter(models.Company.id == 1).first()
        if not company:
            company = db.query(models.Company).first()
        assert company is not None, "Company not found"

        org_id = user.organization_id or company.organization_id or 1

        # Generate auth token
        from auth import create_access_token
        token = create_access_token(data={"sub": user.username, "company_id": company.id})
        headers = {"Authorization": f"Bearer {token}"}

        # 1. TEST POST /categories/unified-create with Integrated Maintenance Config
        category_name = f"Test Category Integrated {int(datetime.datetime.utcnow().timestamp())}"
        payload = {
            "name": category_name,
            "category": "Machinery",
            "icon": "precision_manufacturing",
            "description": "Integrated test category with dynamic maintenance",
            "scope": "organization",
            "fields": [
                {
                    "field_name": "Motor HP",
                    "field_code": "motor_hp",
                    "field_type": "number",
                    "unit": "HP",
                    "is_required": True,
                    "default_value": "15"
                },
                {
                    "field_name": "Voltage Phase",
                    "field_code": "voltage_phase",
                    "field_type": "dropdown",
                    "options_json": json.dumps(["Single Phase", "Three Phase"]),
                    "is_required": True,
                    "default_value": "Three Phase"
                }
            ],
            "document_requirements": [
                {
                    "document_name": "Machinery Purchase Invoice",
                    "document_code": "machinery_invoice",
                    "description": "Original vendor purchase invoice",
                    "is_required": True,
                    "track_expiry": False
                }
            ],
            "is_maintenance_enabled": True,
            "maintenance_fields": [
                {
                    "field_name": "Technician Name",
                    "field_code": "tech_name",
                    "field_type": "text",
                    "is_required": True
                },
                {
                    "field_name": "Operating Hours at Service",
                    "field_code": "operating_hours",
                    "field_type": "number",
                    "unit": "Hours",
                    "is_required": False
                },
                {
                    "field_name": "Lubricant Type",
                    "field_code": "lubricant_type",
                    "field_type": "dropdown",
                    "options_json": json.dumps(["ISO VG 68", "ISO VG 46", "Synthetic Grease"]),
                    "is_required": False
                }
            ],
            "maintenance_document_requirements": [
                {
                    "document_name": "Service Inspection Report",
                    "document_code": "service_report",
                    "description": "Signed inspection and work order sheet",
                    "is_required": True,
                    "allow_multiple": True,
                    "track_expiry": False
                },
                {
                    "document_name": "Spare Parts Invoices",
                    "document_code": "spare_invoice",
                    "description": "Replaced components bill",
                    "is_required": False,
                    "allow_multiple": True,
                    "track_expiry": False
                }
            ]
        }

        resp = client.post("/api/v1/asset-config/categories/unified-create", json=payload, headers=headers)
        assert resp.status_code == 201, f"Failed create category: {resp.text}"
        data = resp.json()
        cat_id = data["id"]
        assert data["name"] == category_name
        assert data["current_version"] == 1
        assert data["is_maintenance_enabled"] is True
        assert data["fields_count"] == 2
        assert data["doc_requirements_count"] == 1
        assert data["maintenance_fields_count"] == 3
        assert data["maintenance_doc_requirements_count"] == 2
        print(f"Step 1 PASS: Category created ID {cat_id} with full integrated config")

        # 2. TEST GET /types/{cat_id}/full-config
        resp_full = client.get(f"/api/v1/asset-config/types/{cat_id}/full-config", headers=headers)
        assert resp_full.status_code == 200, f"Failed get full config: {resp_full.text}"
        full_data = resp_full.json()
        assert len(full_data["asset_fields"]) == 2
        assert len(full_data["asset_document_requirements"]) == 1
        assert len(full_data["maintenance_fields"]) == 3
        assert len(full_data["maintenance_document_requirements"]) == 2
        assert len(full_data["versions"]) >= 1
        print("Step 2 PASS: Full config endpoint verified")

        # 3. TEST GET /types/{cat_id}/maintenance-config
        resp_mc = client.get(f"/api/v1/asset-config/types/{cat_id}/maintenance-config", headers=headers)
        assert resp_mc.status_code == 200, f"Failed get maintenance config: {resp_mc.text}"
        mc_data = resp_mc.json()
        assert mc_data["is_maintenance_enabled"] is True
        assert len(mc_data["fields"]) == 3
        assert len(mc_data["document_requirements"]) == 2
        print("Step 3 PASS: Maintenance config endpoint verified")

        # 4. Create an Asset with this category
        asset_code = f"AST-TEST-{int(datetime.datetime.utcnow().timestamp())}"
        asset_payload = {
            "asset_type_id": cat_id,
            "asset_code": asset_code,
            "name": "Coir De-fibering Machine 1",
            "model": "CDM-2026",
            "location": "Unit 1 Shed",
            "status": "Active",
            "dynamic_fields": {
                "motor_hp": 15,
                "voltage_phase": "Three Phase"
            }
        }
        resp_asset = client.post("/api/v1/assets", json=asset_payload, headers=headers)
        assert resp_asset.status_code == 201, f"Failed create asset: {resp_asset.text}"
        asset_data = resp_asset.json()
        asset_id = asset_data["id"]
        print(f"Step 4 PASS: Asset created ID {asset_id} under category {cat_id}")

        # 5. TEST GET /api/v1/asset-maintenance/asset-config/{asset_id}
        resp_ac = client.get(f"/api/v1/asset-maintenance/asset-config/{asset_id}", headers=headers)
        assert resp_ac.status_code == 200, f"Failed get asset maintenance config: {resp_ac.text}"
        ac_data = resp_ac.json()
        assert ac_data["is_maintenance_enabled"] is True
        assert ac_data["category_id"] == cat_id
        assert len(ac_data["fields"]) == 3
        assert len(ac_data["document_requirements"]) == 2
        print("Step 5 PASS: Asset maintenance dynamic config retrieved successfully")

        # 6. TEST POST /api/v1/asset-maintenance with Dynamic Custom Fields
        maint_code = f"MNT-TEST-{int(datetime.datetime.utcnow().timestamp())}"
        maint_payload = {
            "asset_id": asset_id,
            "maintenance_code": maint_code,
            "maintenance_type": "Periodic Service",
            "maintenance_date": datetime.datetime.utcnow().isoformat(),
            "status": "Scheduled",
            "priority": "Medium",
            "service_center": "Precision Engineering Works",
            "technician_name": "K. Murugan",
            "custom_fields": {
                "tech_name": "K. Murugan",
                "operating_hours": 1250,
                "lubricant_type": "ISO VG 68"
            },
            "particulars": [
                {
                    "particular_type": "Spare Part",
                    "item_description": "V-Belt B-64",
                    "quantity": 2,
                    "unit": "Nos",
                    "unit_price": 450.0,
                    "amount": 900.0
                },
                {
                    "particular_type": "Labour",
                    "item_description": "Greasing & Alignment Labour",
                    "quantity": 1,
                    "unit": "Job",
                    "unit_price": 800.0,
                    "amount": 800.0
                }
            ],
            "initial_payment": {
                "payment_type": "Advance",
                "payment_mode": "Bank Transfer",
                "payment_account": "Primary Bank Account",
                "amount": 500.0,
                "notes": "Advance to service technician"
            }
        }
        resp_maint = client.post("/api/v1/asset-maintenance", json=maint_payload, headers=headers)
        assert resp_maint.status_code == 201, f"Failed create maintenance: {resp_maint.text}"
        maint_data = resp_maint.json()
        maint_id = maint_data["id"]
        assert maint_data["custom_fields"]["tech_name"] == "K. Murugan"
        assert maint_data["custom_fields"]["operating_hours"] == 1250
        assert maint_data["total_cost"] == 1700.0
        assert maint_data["total_paid"] == 500.0
        assert maint_data["total_outstanding"] == 1200.0
        print(f"Step 6 PASS: Maintenance record created ID {maint_id} with dynamic fields and payment voucher")

        # 7. TEST PUT /categories/{cat_id}/unified-update (Version Publication)
        update_payload = payload.copy()
        update_payload["name"] = f"{category_name} - V2 Updated"
        update_payload["fields"].append({
            "field_name": "Serial Model Tag",
            "field_code": "model_tag",
            "field_type": "text",
            "is_required": False
        })
        resp_up = client.put(f"/api/v1/asset-config/categories/{cat_id}/unified-update", json=update_payload, headers=headers)
        assert resp_up.status_code == 200, f"Failed update category: {resp_up.text}"
        up_data = resp_up.json()
        assert up_data["current_version"] == 2
        assert up_data["fields_count"] == 3
        print("Step 7 PASS: Category updated to Version V2 and immutable snapshot recorded")

        # 8. Clean up test records
        db.query(models_assets.AssetMaintenancePayment).filter(models_assets.AssetMaintenancePayment.maintenance_id == maint_id).delete()
        db.query(models_assets.AssetMaintenanceParticular).filter(models_assets.AssetMaintenanceParticular.maintenance_id == maint_id).delete()
        db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.id == maint_id).delete()
        db.query(UniversalAsset).filter(UniversalAsset.id == asset_id).delete()
        db.query(AssetFieldDefinition).filter(AssetFieldDefinition.asset_type_id == cat_id).delete()
        db.query(AssetDocumentRequirement).filter(AssetDocumentRequirement.asset_type_id == cat_id).delete()
        db.query(models_assets.AssetSection).filter(models_assets.AssetSection.asset_type_id == cat_id).delete()
        db.query(models_assets.AssetTypeVersion).filter(models_assets.AssetTypeVersion.asset_type_id == cat_id).delete()
        db.query(AssetType).filter(AssetType.id == cat_id).delete()
        db.commit()
        print("Step 8 PASS: All test fixtures cleanly removed, database is pristine")

    finally:
        db.close()

if __name__ == "__main__":
    test_full_integrated_lifecycle()
    print("\nALL 8 BACKEND INTEGRATION TESTS PASSED WITH 100% SUCCESS!")
