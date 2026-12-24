import os
import sys
from datetime import datetime
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_production_dual_unit.db"
_prod_engine = create_engine(
    f"sqlite:///{SCRATCH_DB.as_posix()}",
    connect_args={"check_same_thread": False},
)
_ProdSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_prod_engine)

client = TestClient(app)


def _get_prod_db():
    db = _ProdSessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture(scope="module")
def prod_env():
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)
    prev_db = app.dependency_overrides.get(database.get_db)
    app.dependency_overrides[get_tenant_db] = _get_prod_db
    app.dependency_overrides[get_registry_db] = _get_prod_db
    app.dependency_overrides[database.get_db] = _get_prod_db

    if SCRATCH_DB.exists():
        _prod_engine.dispose()
        SCRATCH_DB.unlink()

    models.Base.metadata.create_all(bind=_prod_engine)
    db = _ProdSessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9501, org_name="Prod Test Org", code="PTO", is_active=True)
        db.add(org)
        db.commit()

        comp = models.Company(id=9601, name="Prod Test Mill", organization_id=9501, status="Active", is_active=True)
        db.add(comp)
        db.commit()

        sys_role = models.Role(
            name="Prod Admin",
            code="PROD_SYS_ADMIN",
            scope="system",
            is_active=True,
            status="Active",
        )
        db.add(sys_role)
        db.flush()

        user = models.User(
            id=9611,
            username="prod_admin",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
        )
        db.add(user)
        db.flush()
        db.add(models.UserRole(user_id=9611, role_id=sys_role.id, is_active=True))

        emp = models.Employee(company_id=9601, name="Prod Operator", wage_type="Daily", wage_rate=500.0, is_active=True)
        db.add(emp)

        rm = models.Product(
            company_id=9601,
            name="Raw Fiber",
            primary_unit="KG",
            opening_stock_primary=1000.0,
            stock_primary=1000.0,
        )
        fg_manual = models.Product(
            company_id=9601,
            name="Brown Fiber Dual",
            primary_unit="KG",
            secondary_unit="Bundles",
            conversion_factor=35.0,
            auto_convert=False,
            opening_stock_primary=100.0,
            opening_stock_secondary=2.0,
            stock_primary=100.0,
            stock_secondary=2.0,
        )
        fg_auto = models.Product(
            company_id=9601,
            name="Rope Auto",
            primary_unit="KG",
            secondary_unit="Bundles",
            conversion_factor=35.0,
            auto_convert=True,
            opening_stock_primary=70.0,
            opening_stock_secondary=2.0,
            stock_primary=70.0,
            stock_secondary=2.0,
        )
        db.add_all([rm, fg_manual, fg_auto])
        db.flush()

        # Consume 25 KG Raw Fiber per 1 Bundle (Secondary) produced on fg_manual
        db.add(
            models.RatioConfig(
                company_id=9601,
                product_id=fg_manual.id,
                raw_material_product_id=rm.id,
                fg_qty=1.0,
                fg_unit_type="Secondary",
                rm_qty=25.0,
                rm_unit_type="Primary",
            )
        )
        db.commit()
        ids = {
            "emp_id": emp.id,
            "rm_id": rm.id,
            "fg_manual_id": fg_manual.id,
            "fg_auto_id": fg_auto.id,
        }
    finally:
        db.close()

    headers = {
        "Authorization": f"Bearer {auth.create_access_token({'sub': 'prod_admin', 'user_id': 9611, 'role': 'SuperAdmin'})}",
        "X-Company-ID": "9601",
    }
    yield {"headers": headers, **ids}

    app.dependency_overrides.clear()
    if prev_tenant is not None:
        app.dependency_overrides[get_tenant_db] = prev_tenant
    if prev_reg is not None:
        app.dependency_overrides[get_registry_db] = prev_reg
    if prev_db is not None:
        app.dependency_overrides[database.get_db] = prev_db
    _prod_engine.dispose()
    if SCRATCH_DB.exists():
        SCRATCH_DB.unlink()


def test_production_manual_primary_secondary_when_auto_convert_off(prod_env):
    hdrs = prod_env["headers"]
    fg_id = prod_env["fg_manual_id"]
    rm_id = prod_env["rm_id"]
    emp_id = prod_env["emp_id"]

    # 1. Enter independent Primary (100 KG) and Secondary (4 Bundles != 100/35) when auto_convert=False
    r1 = client.post(
        "/inventory/production",
        json={
            "product_id": fg_id,
            "quantity_entered": 100.0,
            "unit_type": "Primary",
            "quantity_primary_produced": 100.0,
            "quantity_secondary_produced": 4.0,
            "handled_by_employee_id": emp_id,
        },
        headers=hdrs,
    )
    assert r1.status_code == 200, r1.text
    e1 = r1.json()
    assert e1["quantity_primary_produced"] == 100.0
    assert e1["quantity_secondary_produced"] == 4.0

    # Verify stock & breakdown + Secondary-based ratio RM deduction (4 Bundles * 25 KG = 100 KG deducted from 1000 -> 900)
    bd1_res = client.get(f"/inventory/products/{fg_id}/stock-breakdown", headers=hdrs)
    assert bd1_res.status_code == 200, bd1_res.text
    bd1 = bd1_res.json()
    assert bd1["production_primary"] == 100.0
    assert bd1["production_secondary"] == 4.0
    assert bd1["computed_stock_primary"] == 200.0  # 100 opening + 100 prod
    assert bd1["computed_stock_secondary"] == 6.0  # 2 opening + 4 prod
    assert bd1["saved_stock_primary"] == 200.0
    assert bd1["saved_stock_secondary"] == 6.0

    rm_bd1_res = client.get(f"/inventory/products/{rm_id}/stock-breakdown", headers=hdrs)
    assert rm_bd1_res.status_code == 200, rm_bd1_res.text
    rm_bd1 = rm_bd1_res.json()
    assert rm_bd1["rm_consumption_primary"] == 100.0
    assert rm_bd1["computed_stock_primary"] == 900.0

    # 2. Secondary-only entry (Primary = 0, Secondary = 3): Primary MUST stay 0.0 (no 3*35 auto-calc)
    r2 = client.post(
        "/inventory/production",
        json={
            "product_id": fg_id,
            "quantity_entered": 3.0,
            "unit_type": "Secondary",
            "quantity_primary_produced": 0.0,
            "quantity_secondary_produced": 3.0,
            "handled_by_employee_id": emp_id,
        },
        headers=hdrs,
    )
    assert r2.status_code == 200, r2.text
    e2 = r2.json()
    assert e2["quantity_primary_produced"] == 0.0
    assert e2["quantity_secondary_produced"] == 3.0

    bd2 = client.get(f"/inventory/products/{fg_id}/stock-breakdown", headers=hdrs).json()
    assert bd2["computed_stock_primary"] == 200.0
    assert bd2["computed_stock_secondary"] == 9.0  # 2 + 4 + 3

    # 3. Edit first entry: change (100 KG, 4 Bundles) -> (150 KG, 5 Bundles)
    u1 = client.put(
        f"/inventory/production/{e1['id']}",
        json={
            "quantity_entered": 150.0,
            "unit_type": "Primary",
            "quantity_primary_produced": 150.0,
            "quantity_secondary_produced": 5.0,
        },
        headers=hdrs,
    )
    assert u1.status_code == 200, u1.text
    assert u1.json()["quantity_primary_produced"] == 150.0
    assert u1.json()["quantity_secondary_produced"] == 5.0

    # Reopen via GET /inventory/production and confirm saved values
    listed = client.get(f"/inventory/production?product_id={fg_id}", headers=hdrs).json()
    matched = next(x for x in listed if x["id"] == e1["id"])
    assert matched["quantity_primary_produced"] == 150.0
    assert matched["quantity_secondary_produced"] == 5.0

    bd3 = client.get(f"/inventory/products/{fg_id}/stock-breakdown", headers=hdrs).json()
    assert bd3["production_primary"] == 150.0
    assert bd3["production_secondary"] == 8.0  # 5 + 3
    assert bd3["computed_stock_primary"] == 250.0  # 100 + 150
    assert bd3["computed_stock_secondary"] == 10.0  # 2 + 5 + 3

    # 4. Delete secondary-only entry & verify clean rollback
    d2 = client.delete(f"/inventory/production/{e2['id']}", headers=hdrs)
    assert d2.status_code == 200, d2.text
    bd4 = client.get(f"/inventory/products/{fg_id}/stock-breakdown", headers=hdrs).json()
    assert bd4["computed_stock_primary"] == 250.0
    assert bd4["computed_stock_secondary"] == 7.0  # 2 + 5


def test_production_auto_convert_on_preserves_ratio_conversion(prod_env):
    hdrs = prod_env["headers"]
    fg_auto_id = prod_env["fg_auto_id"]
    emp_id = prod_env["emp_id"]

    # Product B has auto_convert=True, conv=35, opening=70 KG / 2 Bundles
    res = client.post(
        "/inventory/production",
        json={
            "product_id": fg_auto_id,
            "quantity_entered": 2.0,
            "unit_type": "Secondary",
            "handled_by_employee_id": emp_id,
        },
        headers=hdrs,
    )
    assert res.status_code == 200, res.text
    data = res.json()
    assert data["quantity_primary_produced"] == 70.0
    assert data["quantity_secondary_produced"] == 2.0

    bd_res = client.get(f"/inventory/products/{fg_auto_id}/stock-breakdown", headers=hdrs)
    assert bd_res.status_code == 200, bd_res.text
    bd = bd_res.json()
    assert bd["computed_stock_primary"] == 140.0  # 70 + 70
    assert bd["computed_stock_secondary"] == 4.0  # 2 + 2


def test_production_remarks_create_update_list_and_legacy_null(prod_env):
    hdrs = prod_env["headers"]
    fg_id = prod_env["fg_manual_id"]
    emp_id = prod_env["emp_id"]

    # Create without remark -> null (old/blank record compatibility)
    r_no_rem = client.post(
        "/inventory/production",
        json={
            "product_id": fg_id,
            "quantity_entered": 10.0,
            "unit_type": "Primary",
            "quantity_primary_produced": 10.0,
            "quantity_secondary_produced": 1.0,
            "handled_by_employee_id": emp_id,
        },
        headers=hdrs,
    )
    assert r_no_rem.status_code == 200, r_no_rem.text
    assert r_no_rem.json().get("remarks") is None

    # Create with remark
    r_with_rem = client.post(
        "/inventory/production",
        json={
            "product_id": fg_id,
            "quantity_entered": 20.0,
            "unit_type": "Primary",
            "quantity_primary_produced": 20.0,
            "quantity_secondary_produced": 2.0,
            "handled_by_employee_id": emp_id,
            "remarks": "Batch B2 Moisture OK",
        },
        headers=hdrs,
    )
    assert r_with_rem.status_code == 200, r_with_rem.text
    created = r_with_rem.json()
    assert created["remarks"] == "Batch B2 Moisture OK"

    # Retrieve via list endpoint
    listed = client.get(f"/inventory/production?product_id={fg_id}", headers=hdrs).json()
    found = next(x for x in listed if x["id"] == created["id"])
    assert found["remarks"] == "Batch B2 Moisture OK"

    # Update remark
    upd = client.put(
        f"/inventory/production/{created['id']}",
        json={"remarks": "Verified Final Bale"},
        headers=hdrs,
    )
    assert upd.status_code == 200, upd.text
    assert upd.json()["remarks"] == "Verified Final Bale"

    # Sync /insert and /update also preserve remarks
    sync_ins = client.post(
        "/sync/insert",
        json={
            "table": "product_entries",
            "values": {
                "product_id": fg_id,
                "quantity_entered": 5.0,
                "unit_type": "Primary",
                "quantity_primary_produced": 5.0,
                "quantity_secondary_produced": 1.0,
                "handled_by_employee_id": emp_id,
                "remarks": "Synced Lot 9",
            },
        },
        headers=hdrs,
    )
    assert sync_ins.status_code == 200, sync_ins.text
    sync_id = sync_ins.json()["id"]
    listed2 = client.get(f"/inventory/production?product_id={fg_id}", headers=hdrs).json()
    synced_row = next(x for x in listed2 if x["id"] == sync_id)
    assert synced_row["remarks"] == "Synced Lot 9"

    sync_upd = client.post(
        "/sync/update",
        json={
            "table": "product_entries",
            "values": {"remarks": "Synced Lot 9 Updated"},
            "where": "id = ?",
            "where_args": [sync_id],
        },
        headers=hdrs,
    )
    assert sync_upd.status_code == 200, sync_upd.text
    listed3 = client.get(f"/inventory/production?product_id={fg_id}", headers=hdrs).json()
    synced_row_after = next(x for x in listed3 if x["id"] == sync_id)
    assert synced_row_after["remarks"] == "Synced Lot 9 Updated"
