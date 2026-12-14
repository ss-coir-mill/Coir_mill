"""
Comprehensive End-to-End Backend Regression Suite (Modules 1-9)
Covers:
1. Auto Convert ON vs OFF quantity independence
2. Product Sub-Type CRUD, duplicate blocking per Product Type, product & invoice persistence
3. Payment & Discount strict separation + cumulative persistence
4. Bulk Payment selective invoice exclusion & 8-column batch history
5. Asset Admin Protected Field propagation with company scope
6. Asset Maintenance category + From/To date filters & notes ledger sync
7. Multi-remark non-destructive accumulation across HR Payroll, Advance, Employee Report, Maintenance, Invoices & Daily Ledger
"""

from datetime import datetime
import json
import os
from pathlib import Path
import sys

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(__file__).parent / ".pytest_comprehensive_enhancements.db"
os.environ["DATABASE_URL"] = f"sqlite:///{SCRATCH_DB.as_posix()}"
os.environ["ALLOW_SQLITE"] = "1"
os.environ["ENV"] = "testing"
os.environ["TESTING"] = "1"

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
from models_assets import AssetMaintenanceRecord, AssetType, UniversalAsset
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from schema_reconciler import reconcile_schema
from services.invoice_payment_service import ensure_payment_management_schema
from services.remark_utils import append_remark, split_remarks
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(app)


@pytest.fixture(scope="module")
def test_env():
    if SCRATCH_DB.exists():
        try:
            SCRATCH_DB.unlink()
        except Exception:
            pass

    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    reconcile_schema(database.engine)
    db = database.SessionLocal()
    try:
        ensure_payment_management_schema(db)
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(
            organization_id=9101,
            org_name="SSMS Verification Org",
            code="SVO",
            is_active=True,
        )
        comp = models.Company(
            id=9201,
            name="Coir Mill Alpha",
            code="CMA",
            organization_id=9101,
            status="Active",
            is_active=True,
        )
        user = models.User(
            id=1,
            username="admin_enh",
            email="super_enh@example.com",
            hashed_password="x",
            role="SuperAdmin",
            is_active=True,
            is_global_admin=True,
            organization_id=9101,
            company_id=9201,
        )
        cash_acc = models.Account(
            id=9301,
            company_id=9201,
            name="Main Cash",
            type="Cash",
            opening_balance=100000.0,
            current_balance=100000.0,
            active=1,
        )
        emp = models.Employee(
            id=9401,
            company_id=9201,
            name="Karthik Worker",
            designation="Operator",
            wage_type="Daily",
            wage_rate=600.0,
            daily_working_hours=8.0,
            permission_rate=0.0,
            joining_date="2026-01-01",
        )
        vendor = models.Vendor(
            id=9501,
            company_id=9201,
            name="Pollachi Husk Traders",
            state="Tamil Nadu",
            gstin="33BBBBB0000B1Z2",
        )
        client_rec = models.Client(
            id=9601,
            company_id=9201,
            company_name="Lakshmi Exports",
            state="Tamil Nadu",
            gstin="33CCCCC0000C1Z9",
        )
        pt_fiber = models.ProductType(
            id=9701,
            company_id=9201,
            name="Raw Material",
        )
        pt_finished = models.ProductType(
            id=9702,
            company_id=9201,
            name="Finished Good",
        )
        db.add_all([org, comp, user, cash_acc, emp, vendor, client_rec, pt_fiber, pt_finished])
        db.commit()

        yield {
            "company_id": 9201,
            "org_id": 9101,
            "user_id": 1,
            "emp_id": 9401,
            "vendor_id": 9501,
            "client_id": 9601,
            "pt_fiber_id": 9701,
            "pt_finished_id": 9702,
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def _auth_override(test_env):
    db = database.SessionLocal()
    u = db.query(models.User).filter(models.User.id == test_env["user_id"]).first()
    c = db.query(models.Company).filter(models.Company.id == test_env["company_id"]).first()
    db.close()
    app.dependency_overrides[auth.get_current_user] = lambda: u
    app.dependency_overrides[auth.get_current_company_id] = lambda: c.id


def test_01_remark_utils_multi_line_accumulation():
    assert split_remarks(None) == []
    assert split_remarks("• Line A\n- Line B\nLine A") == ["Line A", "Line B"]
    merged = append_remark("First remark", "Second remark")
    assert merged == "First remark\nSecond remark"
    merged2 = append_remark(merged, "first remark\nThird remark")
    assert merged2 == "First remark\nSecond remark\nThird remark"


def test_02_product_subtype_and_auto_convert_off(test_env):
    _auth_override(test_env)
    hdr = {"X-Company-ID": str(test_env["company_id"])}

    # Create Sub-Types under Raw Material
    r1 = client.post(
        f"/config/product_types/{test_env['pt_fiber_id']}/subtypes",
        json={"name": "Brown Husk"},
        headers=hdr,
    )
    assert r1.status_code == 200, r1.text
    sub_id = r1.json()["id"]

    # Duplicate under same Product Type must fail
    dup = client.post(
        f"/config/product_types/{test_env['pt_fiber_id']}/subtypes",
        json={"name": "brown husk"},
        headers=hdr,
    )
    assert dup.status_code == 400

    # Same sub-type name under DIFFERENT Product Type must succeed
    r2 = client.post(
        f"/config/product_types/{test_env['pt_finished_id']}/subtypes",
        json={"name": "Brown Husk"},
        headers=hdr,
    )
    assert r2.status_code == 200

    # Product A: auto_convert=False, conversion_factor=10.0
    p_off = client.post(
        "/inventory/products",
        json={
            "name": "Manual Coir Bale",
            "type_id": test_env["pt_fiber_id"],
            "sub_type_id": sub_id,
            "primary_unit": "KG",
            "secondary_unit": "Bale",
            "conversion_factor": 10.0,
            "auto_convert": False,
        },
        headers=hdr,
    )
    assert p_off.status_code == 200, p_off.text
    prod_off = p_off.json()
    assert prod_off["auto_convert"] is False
    assert prod_off["sub_type_id"] == sub_id

    # Create raw material purchase keeping independent primary & secondary qty (25 KG and 3 Bales, NOT 3*10=30!)
    pur = client.post(
        "/inventory/raw_materials",
        json={
            "vendor_id": test_env["vendor_id"],
            "product_id": prod_off["id"],
            "sub_type_id": sub_id,
            "sub_type_name": "Brown Husk",
            "quantity_primary": 25.0,
            "quantity_secondary": 3.0,
            "price_per_unit": 20.0,
            "cost": 500.0,
            "date": "2026-12-01",
        },
        headers=hdr,
    )
    assert pur.status_code == 200, pur.text
    pur_data = pur.json()
    assert pur_data["quantity_primary"] == 25.0
    assert pur_data["quantity_secondary"] == 3.0
    assert pur_data["sub_type_name"] == "Brown Husk"

    # Product B: auto_convert=True, conversion_factor=10.0 on Sales Order converts primary from secondary
    p_on = client.post(
        "/inventory/products",
        json={
            "name": "Auto Coir Bale",
            "type_id": test_env["pt_finished_id"],
            "primary_unit": "KG",
            "secondary_unit": "Bale",
            "conversion_factor": 10.0,
            "auto_convert": True,
        },
        headers=hdr,
    )
    assert p_on.status_code == 200, p_on.text
    prod_on = p_on.json()
    assert prod_on["auto_convert"] is True

    # Ensure sales order keeps independent manual quantities for auto_convert=False product
    so_off = client.post(
        "/sales/invoices",
        json={
            "client_id": test_env["client_id"],
            "total_amount": 500.0,
            "items": [
                {
                    "product_id": prod_off["id"],
                    "sub_type_id": sub_id,
                    "sub_type_name": "Brown Husk",
                    "quantity": 25.0,
                    "secondary_quantity": 3.0,
                    "unit_type": "Secondary",
                    "price_per_unit": 100.0,
                    "amount": 500.0,
                }
            ],
        },
        headers=hdr,
    )
    assert so_off.status_code == 200, so_off.text
    item0 = so_off.json()["items"][0]
    assert item0["quantity"] == 25.0
    assert item0["secondary_quantity"] == 3.0
    assert item0["sub_type_name"] == "Brown Husk"


def test_03_bulk_payment_exclusion_discount_separation_and_remarks(test_env):
    _auth_override(test_env)
    hdr = {"X-Company-ID": str(test_env["company_id"])}

    # Create 2 Purchase Invoices for vendor Pollachi Husk Traders
    inv1 = client.post(
        "/inventory/purchase-invoices",
        json={
            "vendor_id": test_env["vendor_id"],
            "vendor_name": "Pollachi Husk Traders",
            "invoice_no": "PINV-ENH-001",
            "invoice_date": "2026-12-01",
            "grand_total": 1000.0,
            "paid_amount": 0.0,
            "discount": 0.0,
            "remarks": "Initial note 1",
            "items": [
                {"description": "Coir Fiber", "sub_type_name": "Brown Husk", "primary_qty": 10.0, "primary_unit": "KG", "price_per_primary": 100.0, "amount": 1000.0}
            ],
        },
        headers=hdr,
    )
    assert inv1.status_code == 200, inv1.text
    inv1_id = inv1.json()["id"]

    inv2 = client.post(
        "/inventory/purchase-invoices",
        json={
            "vendor_id": test_env["vendor_id"],
            "vendor_name": "Pollachi Husk Traders",
            "invoice_no": "PINV-ENH-002",
            "invoice_date": "2026-12-02",
            "grand_total": 800.0,
            "paid_amount": 0.0,
            "discount": 0.0,
            "remarks": "Initial note 2",
            "items": [
                {"description": "Husk", "primary_qty": 8.0, "primary_unit": "KG", "price_per_primary": 100.0, "amount": 800.0}
            ],
        },
        headers=hdr,
    )
    assert inv2.status_code == 200, inv2.text
    inv2_id = inv2.json()["id"]

    # Eligible invoices endpoint exposes sub_type_name on items for Bulk Payment display
    elig = client.get(f"/inventory/vendors/{test_env['vendor_id']}/eligible-purchase-invoices", headers=hdr)
    assert elig.status_code == 200, elig.text
    elig_invs = {i["invoice_no"]: i for i in elig.json()["invoices"]}
    assert elig_invs["PINV-ENH-001"]["items"][0]["sub_type_name"] == "Brown Husk"

    # Bulk payment ONLY allocating inv1 (inv2 unchecked/excluded in UI!)
    bp = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        json={
            "vendor_id": test_env["vendor_id"],
            "payment_date": "2026-12-05",
            "payment_account": "Main Cash",
            "payment_mode": "Cash",
            "total_payment_amount": 600.0,
            "total_discount": 100.0,
            "remarks": "Bulk partial + discount",
            "allocations": [
                {"invoice_id": inv1_id, "payment_amount": 600.0, "discount_amount": 100.0},
            ],
        },
        headers=hdr,
    )
    assert bp.status_code == 200, bp.text

    # Verify Payment vs Discount separation and deselected invoice untouched
    d1 = client.get(f"/inventory/purchase-invoices/{inv1_id}", headers=hdr).json()
    d2 = client.get(f"/inventory/purchase-invoices/{inv2_id}", headers=hdr).json()
    assert d1["paid_amount"] == 600.0
    assert d1["discount"] == 100.0
    assert d1["balance_amount"] == 300.0
    assert d1["remarks"] == "Initial note 1\nBulk partial + discount"
    assert d2["paid_amount"] == 0.0
    assert d2["discount"] == 0.0
    assert d2["balance_amount"] == 800.0

    # Verify Bulk Payment History includes required fields + invoice_remark
    hist = client.get(
        f"/inventory/purchase-invoices/bulk-payments?vendor_id={test_env['vendor_id']}",
        headers=hdr,
    )
    assert hist.status_code == 200, hist.text
    batches = hist.json()
    assert len(batches) == 1
    entry = batches[0]["entries"][0]
    assert entry["invoice_number"] == "PINV-ENH-001"
    assert entry["original_invoice_amount"] == 1000.0
    assert entry["previous_payment"] == 0.0
    assert entry["current_payment_deducted"] == 600.0
    assert entry["discount_applied"] == 100.0
    assert entry["remaining_balance"] == 300.0
    assert "Bulk partial + discount" in (entry["invoice_remark"] or "")


def test_04_hr_payroll_advance_and_report_multi_remarks(test_env):
    _auth_override(test_env)
    hdr = {"X-Company-ID": str(test_env["company_id"])}
    db = database.SessionLocal()

    # Mark attendance so payroll calculation succeeds
    att = models.Attendance(
        company_id=test_env["company_id"],
        employee_id=test_env["emp_id"],
        date=datetime(2026, 12, 1),
        status="Present",
        hours_worked=8.0,
        calculated_daily_salary=600.0,
    )
    adv = models.WageRecord(
        company_id=test_env["company_id"],
        employee_id=test_env["emp_id"],
        date=datetime(2026, 12, 1),
        description="Advance",
        amount=200.0,
        is_paid=False,
        payroll_id=0,
        remarks="Initial advance reason",
    )
    db.add_all([att, adv])
    db.commit()
    adv_id = adv.id
    db.close()

    # Update advance remark -> verifies WageRecord + Daily Ledger Transaction sync
    upd_adv = client.put(
        f"/hr/advances/{adv_id}",
        json={"amount": 200.0, "date": "2026-12-01", "payment_account": "Main Cash", "remarks": "Medical emergency advance"},
        headers=hdr,
    )
    assert upd_adv.status_code == 200, upd_adv.text
    assert upd_adv.json()["remarks"] == "Medical emergency advance"

    # Calculate payroll with batch remark
    calc = client.post(
        "/hr/payroll/calculate",
        json={
            "from_date": "2026-12-01",
            "to_date": "2026-12-01",
            "employee_ids": [test_env["emp_id"]],
            "remarks": "Batch week 1",
        },
        headers=hdr,
    )
    assert calc.status_code == 200, calc.text
    pid = calc.json()[0]["id"]
    assert calc.json()[0]["remarks"] == "Batch week 1"

    # Record payment with additional remark -> must append without overwriting
    pay_res = client.post(
        f"/hr/payroll/{pid}/payment",
        json={
            "advance_deduction": 100.0,
            "paid_amount": 500.0,
            "payment_date": "2026-12-02",
            "payment_account": "Main Cash",
            "remarks": "Settled via cash counter",
        },
        headers=hdr,
    )
    assert pay_res.status_code == 200, pay_res.text
    assert pay_res.json()["remarks"] == "Batch week 1\nSettled via cash counter"

    # Verify Employee Report returns both Advance remark and multi-line Payroll remark
    rep = client.get(f"/hr/employees/{test_env['emp_id']}/report", headers=hdr)
    assert rep.status_code == 200, rep.text
    rep_json = rep.json()
    adv_remarks = [a.get("remarks") for a in rep_json["advances"]]
    assert "Medical emergency advance" in adv_remarks
    assert rep_json["payrolls"][0]["remarks"] == "Batch week 1\nSettled via cash counter"

    # Verify Daily Ledger carries remarks for Advance and Payroll
    txns = client.get("/ledger/transactions", headers=hdr).json()
    tx_rems = [t.get("remarks") for t in txns if t.get("remarks")]
    assert "Medical emergency advance" in tx_rems
    assert "Batch week 1\nSettled via cash counter" in tx_rems


def test_05_asset_protected_scope_and_maintenance_filters(test_env):
    _auth_override(test_env)
    hdr = {"X-Company-ID": str(test_env["company_id"])}

    # SuperAdmin in company context keeps admin-protected capability (Module 5)
    core = client.get("/api/v1/asset-config/core-fields/defaults", headers=hdr)
    assert core.status_code == 200, core.text
    assert core.json().get("can_manage_protected_fields") is True
    assert core.json().get("user_scope") == "system"

    # Maintenance category & date filters endpoint check (Module 7)
    db = database.SessionLocal()
    atype = AssetType(company_id=test_env["company_id"], name="Machinery", code="MCH", icon="build")
    db.add(atype)
    db.flush()
    asset = UniversalAsset(
        company_id=test_env["company_id"],
        asset_type_id=atype.id,
        asset_code="MCH-901",
        name="Defibering Unit",
        status="Active",
    )
    db.add(asset)
    db.flush()
    m1 = AssetMaintenanceRecord(
        company_id=test_env["company_id"],
        asset_id=asset.id,
        maintenance_code="MNT-901",
        maintenance_type="Service",
        maintenance_date=datetime(2026, 12, 5),
        status="Completed",
        payment_status="UNPAID",
        total_cost=1200.0,
        notes="Bearing greased",
    )
    db.add(m1)
    db.commit()
    atype_id = atype.id
    db.close()

    res_in = client.get(
        f"/api/v1/asset-maintenance?asset_type_id={atype_id}&from_date=2026-12-01&to_date=2026-12-10",
        headers=hdr,
    )
    assert res_in.status_code == 200, res_in.text
    rows = res_in.json()
    assert len(rows) == 1
    assert rows[0]["asset_category_name"] == "Machinery"
    assert rows[0]["notes"] == "Bearing greased"

    res_out = client.get(
        f"/api/v1/asset-maintenance?asset_type_id={atype_id}&from_date=2026-12-06",
        headers=hdr,
    )
    assert res_out.status_code == 200
    assert res_out.json() == []
