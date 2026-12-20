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
from services.financial_period_service import ensure_financial_period_tables
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_financial_period.db"
_fp_engine = create_engine(
    f"sqlite:///{SCRATCH_DB.as_posix()}",
    connect_args={"check_same_thread": False},
)
_FpSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_fp_engine)

client = TestClient(app)


def _get_fp_db():
    db = _FpSessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture(scope="module")
def fp_env():
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)
    prev_db = app.dependency_overrides.get(database.get_db)
    app.dependency_overrides[get_tenant_db] = _get_fp_db
    app.dependency_overrides[get_registry_db] = _get_fp_db
    app.dependency_overrides[database.get_db] = _get_fp_db

    if SCRATCH_DB.exists():
        _fp_engine.dispose()
        SCRATCH_DB.unlink()

    models.Base.metadata.create_all(bind=_fp_engine)
    db = _FpSessionLocal()
    try:
        ensure_financial_period_tables(db)
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9101, org_name="FP Org", code="FPO", is_active=True)
        db.add(org)
        db.commit()

        c1 = models.Company(id=9201, name="FP Mill A", organization_id=9101, status="Active", is_active=True)
        c2 = models.Company(id=9202, name="FP Mill B", organization_id=9101, status="Active", is_active=True)
        db.add_all([c1, c2])
        db.commit()

        role_admin = models.Role(name="FP Admin", code="FP_ADMIN", scope="company", organization_id=9101, is_active=True, status="Active")
        role_ro = models.Role(name="FP ReadOnly", code="FP_RO", scope="company", organization_id=9101, is_active=True, status="Active")
        db.add_all([role_admin, role_ro])
        db.commit()
        db.refresh(role_admin)
        db.refresh(role_ro)

        for p in db.query(models.Permission).all():
            if (p.scope or "").lower() != "system":
                db.add(models.RolePermission(role_id=role_admin.id, permission_id=p.id))
            if p.permission_code in ("ledger.periods.view", "ledger.daily.view", "ledger.accounts.view"):
                db.add(models.RolePermission(role_id=role_ro.id, permission_id=p.id))
        db.commit()

        u_admin = models.User(
            username="fp_admin",
            hashed_password="x",
            role="SuperAdmin",
            is_global_admin=True,
            organization_id=9101,
            company_id=9201,
            is_active=True,
            status="Active",
        )
        u_ro = models.User(
            username="fp_ro",
            hashed_password="x",
            role="ReadOnly",
            is_global_admin=False,
            organization_id=9101,
            company_id=9201,
            is_active=True,
            status="Active",
        )
        db.add_all([u_admin, u_ro])
        db.commit()
        db.refresh(u_admin)
        db.refresh(u_ro)

        db.add(models.UserRole(user_id=u_admin.id, role_id=role_admin.id, company_id=9201, is_active=True))
        db.add(models.UserRole(user_id=u_ro.id, role_id=role_ro.id, company_id=9201, is_active=True))

        emp = models.Employee(company_id=9201, name="Rajan Worker", wage_type="Daily", wage_rate=500.0)
        cli = models.Client(company_id=9201, company_name="Sunrise Traders", contact_person="Suresh", phone="9999999999", address="Pollachi")
        ven = models.Vendor(company_id=9201, name="Coco Husk Suppliers", contact_person="Mohan", phone="8888888888")
        acc_cash = models.Account(company_id=9201, name="Petty Cash", type="Cash", opening_balance=10000.0, current_balance=10000.0, active=1)
        acc_bank = models.Account(company_id=9201, name="HDFC Current", type="Bank", opening_balance=50000.0, current_balance=50000.0, active=1)
        emp_b = models.Employee(company_id=9202, name="Company B Worker", wage_type="Daily", wage_rate=450.0)
        db.add_all([emp, cli, ven, acc_cash, acc_bank, emp_b])
        db.commit()
        db.refresh(emp)
        db.refresh(cli)
        db.refresh(ven)
        db.refresh(acc_cash)
        db.refresh(acc_bank)

        admin_tok = auth.create_access_token({"sub": u_admin.username, "role": "SuperAdmin"})
        ro_tok = auth.create_access_token({"sub": u_ro.username, "role": "ReadOnly"})
        yield {
            "db": db,
            "h1": {"Authorization": f"Bearer {admin_tok}", "X-Company-ID": "9201"},
            "h2": {"Authorization": f"Bearer {admin_tok}", "X-Company-ID": "9202"},
            "h_ro": {"Authorization": f"Bearer {ro_tok}", "X-Company-ID": "9201"},
            "emp_id": emp.id,
            "client_id": cli.id,
            "vendor_id": ven.id,
            "cash_id": acc_cash.id,
            "bank_id": acc_bank.id,
        }
    finally:
        if prev_tenant is not None:
            app.dependency_overrides[get_tenant_db] = prev_tenant
        else:
            app.dependency_overrides.pop(get_tenant_db, None)
        if prev_reg is not None:
            app.dependency_overrides[get_registry_db] = prev_reg
        else:
            app.dependency_overrides.pop(get_registry_db, None)
        if prev_db is not None:
            app.dependency_overrides[database.get_db] = prev_db
        else:
            app.dependency_overrides.pop(database.get_db, None)
        db.close()
        _fp_engine.dispose()


def test_period_creation_overlap_duplicate_and_isolation(fp_env):
    h1, h2 = fp_env["h1"], fp_env["h2"]
    r1 = client.post(
        "/financial-periods",
        json={"name": "FY 2026-27", "start_date": "2026-04-01", "end_date": "2027-03-31"},
        headers=h1,
    )
    assert r1.status_code == 200, r1.text
    assert r1.json()["is_initial"] is True
    assert r1.json()["status"] == "Open"

    # Duplicate name blocked
    r_dup = client.post(
        "/financial-periods",
        json={"name": "FY 2026-27", "start_date": "2027-04-01", "end_date": "2028-03-31"},
        headers=h1,
    )
    assert r_dup.status_code == 400

    # Overlapping date window blocked
    r_ov = client.post(
        "/financial-periods",
        json={"name": "Overlap Period", "start_date": "2027-01-01", "end_date": "2027-12-31"},
        headers=h1,
    )
    assert r_ov.status_code == 400

    # Company B is isolated and can create its own FY 2026-27
    r_b = client.post(
        "/financial-periods",
        json={"name": "FY 2026-27", "start_date": "2026-04-01", "end_date": "2027-03-31"},
        headers=h2,
    )
    assert r_b.status_code == 200, r_b.text
    list_b = client.get("/financial-periods", headers=h2).json()
    assert len(list_b) == 1 and list_b[0]["company_id"] == 9202


def test_all_four_categories_closing_asof_carryforward_and_reopen_recalc(fp_env):
    db = fp_env["db"]
    h1 = fp_env["h1"]
    h_ro = fp_env["h_ro"]
    p_list = client.get("/financial-periods", headers=h1).json()
    p1_id = p_list[0]["id"]

    # ReadOnly cannot set opening balance or close period
    ro_try = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "employee_advance", "entity_id": fp_env["emp_id"], "opening_balance": 1000, "balance_direction": "debit"},
        headers=h_ro,
    )
    assert ro_try.status_code == 403

    # 1. Set initial openings across all 4 categories (including Credit/Debit directions)
    # Employee Advance: 5000 Dr
    r_oa = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "employee_advance", "entity_id": fp_env["emp_id"], "opening_balance": 5000.0, "balance_direction": "debit", "reference": "OPEN-EMP-1"},
        headers=h1,
    )
    assert r_oa.status_code == 200, r_oa.text

    # Client: 2000 Cr (client advance held by company -> signed -2000)
    r_oc = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "client", "entity_id": fp_env["client_id"], "opening_balance": 2000.0, "balance_direction": "credit", "reference": "OPEN-CLI-1"},
        headers=h1,
    )
    assert r_oc.status_code == 200, r_oc.text

    # Vendor: 12000 Cr (payable to vendor -> signed +12000)
    r_ov = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "vendor", "entity_id": fp_env["vendor_id"], "opening_balance": 12000.0, "balance_direction": "credit", "reference": "OPEN-VEN-1"},
        headers=h1,
    )
    assert r_ov.status_code == 200, r_ov.text

    # Import explicit scalar account openings (Petty Cash=10000 Dr, HDFC=50000 Dr)
    r_imp = client.post(f"/financial-periods/{p1_id}/import-account-openings", headers=h1)
    assert r_imp.status_code == 200 and r_imp.json()["imported_count"] == 2

    # 2. Seed posted movements across all 4 categories + non-posted noise (Draft/Cancelled/Salary Payment)
    # 2a. Employee Advance: +3000 Advance, -1500 Advance Deduction, plus ordinary salary Payment + Daily Wage (must NOT affect advance!)
    db.add(models.Payroll(company_id=9201, id=8001, employee_id=fp_env["emp_id"], from_date="2026-05-01", to_date="2026-05-31", create_date="2026-06-01", wage_type="Daily", gross_salary=10000.0, advance_deduction=1500.0, net_salary=8500.0, paid_amount=8500.0, balance=0.0, status="Paid"))
    db.add_all([
        models.WageRecord(company_id=9201, employee_id=fp_env["emp_id"], date=datetime(2026, 4, 15), description="Advance", amount=3000.0, is_paid=True),
        models.WageRecord(company_id=9201, employee_id=fp_env["emp_id"], date=datetime(2026, 5, 31), description="Advance Deduction", amount=1500.0, payroll_id=8001, is_paid=True),
        models.WageRecord(company_id=9201, employee_id=fp_env["emp_id"], date=datetime(2026, 5, 31), description="Payment", amount=8500.0, payroll_id=8001, is_paid=True),
        models.WageRecord(company_id=9201, employee_id=fp_env["emp_id"], date=datetime(2026, 5, 20), description="Daily Wage (Present) @ 500.0", amount=500.0, is_paid=True),
    ])

    # 2b. Client: Sales Order 9001 billed via GstInvoice 9101 (15000) -> NO double count of 9001! + Draft GST Invoice 9102 (ignored!) + Receipt 5500 (5000 + 500 discount)
    db.add(models.Invoice(company_id=9201, id=9001, client_id=fp_env["client_id"], date=datetime(2026, 4, 20), total_amount=15000.0, payment_status="Paid", paid_amount=5000.0, discount=500.0))
    db.add(models.GstInvoice(company_id=9201, id=9101, sale_id=9001, invoice_no="GINV-001", date="2026-04-20", customer_id=fp_env["client_id"], grand_total=15000.0, paid_amount=5000.0, discount=500.0, balance_amount=9500.0, status="Partially Paid"))
    db.add(models.GstInvoice(company_id=9201, id=9102, invoice_no="GINV-DRAFT", date="2026-04-22", customer_id=fp_env["client_id"], grand_total=9999.0, status="Draft"))
    db.add(models.InvoicePayment(company_id=9201, invoice_type="gst_invoice", invoice_id=9101, source_order_id=9001, party_type="client", party_id=fp_env["client_id"], invoice_no="GINV-001", payment_date="2026-05-10", amount=5000.0, discount_amount=500.0, payment_account="HDFC Current", payment_mode="Bank"))

    # 2c. Vendor: Purchase Order 7001 billed via PurchaseInvoice 7101 (20000) -> NO double count! + Cancelled PO (ignored!) + Payment 7000
    db.add(models.RawMaterialPurchase(company_id=9201, id=7001, vendor_id=fp_env["vendor_id"], date=datetime(2026, 4, 10), cost=20000.0, payment_status="Partially Paid", paid_amount=7000.0))
    db.add(models.PurchaseInvoice(company_id=9201, id=7101, purchase_id=7001, vendor_id=fp_env["vendor_id"], invoice_no="PINV-001", invoice_date="2026-04-10", grand_total=20000.0, paid_amount=7000.0, balance_amount=13000.0, status="Partially Paid"))
    db.add(models.RawMaterialPurchase(company_id=9201, id=7002, vendor_id=fp_env["vendor_id"], date=datetime(2026, 4, 11), cost=8888.0, payment_status="Cancelled"))
    db.add(models.InvoicePayment(company_id=9201, invoice_type="purchase_invoice", invoice_id=7101, source_order_id=7001, party_type="vendor", party_id=fp_env["vendor_id"], invoice_no="PINV-001", payment_date="2026-05-05", amount=7000.0, discount_amount=0.0, payment_account="Petty Cash", payment_mode="Cash"))

    # 2d. Payment Accounts: Receipt into HDFC +5000, Payment from Petty Cash -7000, Transfer HDFC -> Petty Cash (3000)
    db.add_all([
        models.Transaction(company_id=9201, txn_date="2026-05-10", txn_type="Credit", module="Sales", amount=5000.0, payment_account="HDFC Current", description="Client Receipt GINV-001"),
        models.Transaction(company_id=9201, txn_date="2026-05-05", txn_type="Debit", module="Purchases", amount=7000.0, payment_account="Petty Cash", description="Vendor Pay PINV-001"),
        models.Transaction(company_id=9201, txn_date="2026-06-01", txn_type="Debit", module="Account Transfer", amount=3000.0, payment_account="HDFC Current", description="Cash withdrawal to Petty Cash", source_module="ACCOUNT_TRANSFER", source_record_id=1),
        models.Transaction(company_id=9201, txn_date="2026-06-01", txn_type="Credit", module="Account Transfer", amount=3000.0, payment_account="Petty Cash", description="Cash deposit from HDFC Current", source_module="ACCOUNT_TRANSFER", source_record_id=1),
    ])
    db.commit()

    # Check calculated closing balances:
    # Employee Advance: 5000 + 3000 - 1500 = 6500 Dr
    # Client: (-2000) + 15000 - 5500 = +7500 Dr
    # Vendor: 12000 + 20000 - 7000 = 25000 Cr
    # Petty Cash: 10000 + 3000 - 7000 = 6000 Dr
    # HDFC Current: 50000 + 5000 - 3000 = 52000 Dr
    b_all = client.get(f"/financial-periods/{p1_id}/balances", headers=h1).json()["items"]
    by_key = {(r["entity_type"], r["entity_id"]): r for r in b_all}
    assert by_key[("employee_advance", fp_env["emp_id"])]["closing_balance"] == 6500.0
    assert by_key[("employee_advance", fp_env["emp_id"])]["closing_direction"] == "debit"
    assert by_key[("client", fp_env["client_id"])]["closing_balance"] == 7500.0
    assert by_key[("client", fp_env["client_id"])]["closing_direction"] == "debit"
    assert by_key[("vendor", fp_env["vendor_id"])]["closing_balance"] == 25000.0
    assert by_key[("vendor", fp_env["vendor_id"])]["closing_direction"] == "credit"
    assert by_key[("payment_account", fp_env["cash_id"])]["closing_balance"] == 6000.0
    assert by_key[("payment_account", fp_env["bank_id"])]["closing_balance"] == 52000.0

    # Date-wise / As-Of Balance on 2026-04-30 (before May transactions):
    # Employee Advance as of 2026-04-30 = 5000 + 3000 = 8000 Dr
    b_apr = client.get(f"/financial-periods/{p1_id}/ledger/employee_advance/{fp_env['emp_id']}?to_date=2026-04-30", headers=h1).json()
    assert b_apr["statement"]["as_of_balance"] == 8000.0

    # 3. Close FY 2026-27 -> carries forward automatically into FY 2027-28 (without creating duplicate TX rows!)
    tx_count_before = db.query(models.Transaction).filter(models.Transaction.company_id == 9201).count()
    c_res = client.post(
        f"/financial-periods/{p1_id}/close",
        json={"create_next_period": True, "next_period_name": "FY 2027-28"},
        headers=h1,
    )
    assert c_res.status_code == 200, c_res.text
    p2_id = c_res.json()["next_period"]["id"]
    tx_count_after = db.query(models.Transaction).filter(models.Transaction.company_id == 9201).count()
    assert tx_count_after == tx_count_before

    # Verify FY 2027-28 opening balances match exact FY 2026-27 closings
    b2_all = client.get(f"/financial-periods/{p2_id}/balances", headers=h1).json()["items"]
    by2 = {(r["entity_type"], r["entity_id"]): r for r in b2_all}
    assert by2[("employee_advance", fp_env["emp_id"])]["opening_balance"] == 6500.0
    assert by2[("client", fp_env["client_id"])]["opening_balance"] == 7500.0
    assert by2[("vendor", fp_env["vendor_id"])]["opening_balance"] == 25000.0
    assert by2[("vendor", fp_env["vendor_id"])]["opening_direction"] == "credit"
    assert by2[("payment_account", fp_env["cash_id"])]["opening_balance"] == 6000.0
    assert by2[("payment_account", fp_env["bank_id"])]["opening_balance"] == 52000.0

    # 4. Closed Period Protection: posting a ledger transaction inside Closed FY 2026-27 fails
    blocked = client.post(
        "/ledger/transactions",
        json=[{
            "txn_date": "2026-06-15",
            "txn_type": "Credit",
            "module": "General Income",
            "amount": 1000.0,
            "payment_account": "Petty Cash",
            "description": "Blocked backdated income",
        }],
        headers=h1,
    )
    assert blocked.status_code == 400

    # 5. Reopen FY 2026-27 with reason -> post backdated +1000 receipt -> close / recalculate -> FY 2027-28 Petty Cash opening updates 6000 -> 7000!
    ro_open = client.post(f"/financial-periods/{p1_id}/reopen", json={"reason": "Audit adjustment for June cash deposit"}, headers=h1)
    assert ro_open.status_code == 200, ro_open.text

    allowed = client.post(
        "/ledger/transactions",
        json=[{
            "txn_date": "2026-06-15",
            "txn_type": "Credit",
            "module": "General Income",
            "amount": 1000.0,
            "payment_account": "Petty Cash",
            "description": "Authorized backdated cash deposit",
        }],
        headers=h1,
    )
    assert allowed.status_code in (200, 201), allowed.text

    rc_res = client.post(f"/financial-periods/{p1_id}/recalculate", headers=h1)
    assert rc_res.status_code == 200, rc_res.text

    b2_recalc = client.get(f"/financial-periods/{p2_id}/balances", headers=h1).json()["items"]
    by2_after = {(r["entity_type"], r["entity_id"]): r for r in b2_recalc}
    assert by2_after[("payment_account", fp_env["cash_id"])]["opening_balance"] == 7000.0


def test_org_admin_stale_company_1_or_omitted_header_resolves_to_org_company_never_404_or_cross_org(fp_env):
    db = _FpSessionLocal()
    try:
        other_org = models.Organization(organization_id=9100, org_name="Other Org", code="OTH", is_active=True)
        c_other = models.Company(id=301, name="Other Lower ID Co", organization_id=9100, status="Active", is_active=True)
        org_role = models.Role(
            name="Org Admin Role",
            code="FP_ORG_ADMIN",
            scope="organisation",
            organization_id=9101,
            is_active=True,
            status="Active",
        )
        db.add_all([other_org, c_other, org_role])
        db.flush()
        for p in db.query(models.Permission).filter(models.Permission.permission_code.like("ledger.periods%")).all():
            db.add(models.RolePermission(role_id=org_role.id, permission_id=p.id))
        u_org = models.User(
            username="fp_org_admin_noco",
            hashed_password="x",
            role="OrgAdmin",
            is_global_admin=False,
            organization_id=9101,
            company_id=None,
            is_active=True,
            status="Active",
        )
        db.add(u_org)
        db.flush()
        db.add(models.UserRole(user_id=u_org.id, role_id=org_role.id, organization_id=9101, is_active=True))
        db.commit()
    finally:
        db.close()

    tok = auth.create_access_token(data={"sub": "fp_org_admin_noco", "role": "OrgAdmin"})

    # Omitted header -> resolves to org 9101 company 9201 (NOT lower-ID 301 from org 9100)
    r_no_hdr = client.get("/financial-periods", headers={"Authorization": f"Bearer {tok}"})
    assert r_no_hdr.status_code == 200, r_no_hdr.text
    assert all(p["company_id"] == 9201 for p in r_no_hdr.json())

    # Stale legacy client X-Company-ID: 1 -> resolves to org 9101 company 9201 cleanly
    r_stale_1 = client.get("/financial-periods", headers={"Authorization": f"Bearer {tok}", "X-Company-ID": "1"})
    assert r_stale_1.status_code == 200, r_stale_1.text
    assert all(p["company_id"] == 9201 for p in r_stale_1.json())

    r_sug = client.get("/financial-periods/suggest-default", headers={"Authorization": f"Bearer {tok}", "X-Company-ID": "1"})
    assert r_sug.status_code == 200, r_sug.text

    # Explicit bogus non-1 ID still returns strict 404
    r_bad = client.get("/financial-periods", headers={"Authorization": f"Bearer {tok}", "X-Company-ID": "99999"})
    assert r_bad.status_code == 404, r_bad.text
    assert "99999" in r_bad.text


def test_employee_active_inactive_toggle_preserves_history_and_filters_lists(fp_env):
    h1 = fp_env["h1"]
    emp_id = fp_env["emp_id"]

    # Record an advance in WageRecord so we verify history stays intact when toggled inactive
    db = _FpSessionLocal()
    try:
        db.add(models.WageRecord(company_id=9201, employee_id=emp_id, date=datetime(2027, 5, 5), description="Advance", amount=500.0, is_paid=True))
        db.commit()
    finally:
        db.close()

    # Toggle employee inactive via PUT /hr/employees/{id}
    r_inact = client.put(f"/hr/employees/{emp_id}", json={"is_active": False}, headers=h1)
    assert r_inact.status_code == 200, r_inact.text
    assert r_inact.json()["is_active"] is False

    # Default listing keeps record available; active_only=true excludes; active_only=false lists inactive
    all_emps = client.get("/hr/employees", headers=h1).json()
    assert any(e["id"] == emp_id and e["is_active"] is False for e in all_emps)
    act_only = client.get("/hr/employees?active_only=true", headers=h1).json()
    assert all(e["id"] != emp_id for e in act_only)
    inact_only = client.get("/hr/employees?active_only=false", headers=h1).json()
    assert any(e["id"] == emp_id for e in inact_only)

    # Employee history & report still accessible while inactive
    r_rep = client.get(f"/hr/employees/{emp_id}/report?from_date=2027-04-01&to_date=2027-06-30", headers=h1)
    assert r_rep.status_code == 200, r_rep.text
    assert r_rep.json()["employee"]["is_active"] is False
    assert r_rep.json()["summary"]["period_advance_taken"] == 500.0

    # Auto payroll generation without explicit employee_ids skips inactive employees
    r_pay = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2027-05-01", "to_date": "2027-05-31", "wage_types": ["Daily"]},
        headers=h1,
    )
    assert r_pay.status_code == 200, r_pay.text
    assert all(p["employee_id"] != emp_id for p in r_pay.json())

    # Reactivate cleanly
    r_react = client.put(f"/hr/employees/{emp_id}", json={"is_active": True}, headers=h1)
    assert r_react.status_code == 200, r_react.text
    assert r_react.json()["is_active"] is True


def test_employee_advance_opening_balance_in_ledger_and_report_and_daily_ledger_integration(fp_env):
    h2 = fp_env["h2"]
    db = _FpSessionLocal()
    try:
        emp2 = models.Employee(company_id=9202, name="Inactive Safe Worker", wage_type="Daily", wage_rate=600.0, is_active=True)
        cli2 = models.Client(company_id=9202, company_name="Kovai Coir Buyers", contact_person="K", phone="9111111111")
        ven2 = models.Vendor(company_id=9202, name="Pollachi Fiber Mill", contact_person="P", phone="9222222222")
        acc2 = models.Account(company_id=9202, name="Co 2 Cash", type="Cash", opening_balance=12000.0, current_balance=12000.0, active=1)
        db.add_all([emp2, cli2, ven2, acc2])
        db.commit()
        db.refresh(emp2)
        db.refresh(cli2)
        db.refresh(ven2)
        db.refresh(acc2)
        emp2_id, cli2_id, ven2_id, acc2_id = emp2.id, cli2.id, ven2.id, acc2.id
    finally:
        db.close()

    # Use existing initial period for Company 9202 created earlier in module fixture
    existing_periods = client.get("/financial-periods", headers=h2).json()
    p1_id = existing_periods[0]["id"]

    # Set opening balances for all 4 entity types
    assert client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "employee_advance", "entity_id": emp2_id, "opening_balance": 2000.0, "balance_direction": "debit"},
        headers=h2,
    ).status_code == 200
    assert client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "client", "entity_id": cli2_id, "opening_balance": 8000.0, "balance_direction": "debit"},
        headers=h2,
    ).status_code == 200
    assert client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "vendor", "entity_id": ven2_id, "opening_balance": 5000.0, "balance_direction": "credit"},
        headers=h2,
    ).status_code == 200
    assert client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "payment_account", "entity_id": acc2_id, "opening_balance": 15000.0, "balance_direction": "debit"},
        headers=h2,
    ).status_code == 200

    # Payment account opening update syncs back into initial Open period via POST /ledger/accounts + recalculate
    r_upd_acc = client.post(
        "/ledger/accounts",
        json=[{"name": "Co 2 Cash", "type": "Cash", "opening_balance": 18000.0, "current_balance": 18000.0, "active": 1}],
        headers=h2,
    )
    assert r_upd_acc.status_code == 200, r_upd_acc.text
    r_recalc = client.post(f"/ledger/accounts/{acc2_id}/recalculate", headers=h2)
    assert r_recalc.status_code == 200, r_recalc.text

    # Record +1000 Advance in FY 2026-27 (WageRecord + Daily Ledger Transaction)
    db2 = _FpSessionLocal()
    try:
        wr = models.WageRecord(company_id=9202, employee_id=emp2_id, date=datetime(2026, 8, 10), description="Advance", amount=1000.0, is_paid=True)
        db2.add(wr)
        db2.commit()
    finally:
        db2.close()
    r_adv_tx = client.post(
        "/ledger/transactions",
        json=[{
            "txn_date": "2026-08-10",
            "txn_type": "Debit",
            "module": "HR",
            "category": "Advance",
            "amount": 1000.0,
            "payment_account": "Co 2 Cash",
            "description": f"Employee Advance - Inactive Safe Worker (Emp ID: {emp2_id})",
        }],
        headers=h2,
    )
    assert r_adv_tx.status_code in (200, 201), r_adv_tx.text

    # Employee Advance Ledger & Employee Report both include Opening Balance (2000 + 1000 = 3000)
    r_al = client.get(f"/hr/employees/{emp2_id}/advance-ledger?period_id={p1_id}", headers=h2)
    assert r_al.status_code == 200, r_al.text
    al = r_al.json()
    assert al["opening_signed"] == 2000.0
    assert al["closing_signed"] == 3000.0

    r_rep = client.get(f"/hr/employees/{emp2_id}/report?from_date=2026-04-01&to_date=2027-03-31", headers=h2)
    assert r_rep.status_code == 200, r_rep.text
    assert r_rep.json()["summary"]["opening_advance_balance"] == 2000.0
    assert r_rep.json()["summary"]["current_advance_balance"] == 3000.0

    # Daily Ledger API shows Opening Balance (18000) + Advance Debit (-1000) -> Closing 17000, no duplicates
    r_dl = client.get(f"/financial-periods/daily-ledger?period_id={p1_id}", headers=h2)
    assert r_dl.status_code == 200, r_dl.text
    dl = r_dl.json()
    assert dl["summary"]["opening_signed"] == 18000.0
    assert dl["summary"]["total_debit"] == 1000.0
    assert dl["summary"]["closing_signed"] == 17000.0
    cash_open_entry = next(e for e in dl["opening_entries"] if e["payment_account"] == "Co 2 Cash")
    assert cash_open_entry["is_opening_entry"] is True
    assert cash_open_entry["amount"] == 18000.0

    # Close FY 2026-27 & Carry Forward into FY 2027-28 -> Client/Vendor/Employee/Cash carry forward cleanly
    r_close = client.post(
        f"/financial-periods/{p1_id}/close",
        json={"create_next_period": True, "next_period_name": "FY 2027-28"},
        headers=h2,
    )
    assert r_close.status_code == 200, r_close.text
    p2_id = r_close.json()["next_period"]["id"]

    # Entity balances endpoint verifies Client 8000 Dr, Vendor 5000 Cr, Emp 3000 Dr, Cash 17000 Dr in FY 2027-28
    eb_client = client.get(f"/financial-periods/entity-balances?entity_type=client&period_id={p2_id}", headers=h2).json()["items"]
    assert next(i for i in eb_client if i["entity_id"] == cli2_id)["opening_balance"] == 8000.0
    eb_vendor = client.get(f"/financial-periods/entity-balances?entity_type=vendor&period_id={p2_id}", headers=h2).json()["items"]
    assert next(i for i in eb_vendor if i["entity_id"] == ven2_id)["opening_balance"] == 5000.0
    eb_emp = client.get(f"/financial-periods/entity-balances?entity_type=employee_advance&period_id={p2_id}", headers=h2).json()["items"]
    assert next(i for i in eb_emp if i["entity_id"] == emp2_id)["opening_balance"] == 3000.0

    r_dl2 = client.get(f"/financial-periods/daily-ledger?period_id={p2_id}", headers=h2).json()
    assert r_dl2["summary"]["opening_signed"] == 17000.0
    assert len(r_dl2["transactions"]) == 0


def test_dedup_gst_customer_vs_client_and_orphan_payment_and_sales_order_guard(fp_env):
    """
    Regression test for production duplicate/incorrect ledger balances:
      1. GstInvoice.customer_id holds GstCustomer.id (NOT Client.id), which may collide numerically with another Client.id.
      2. Linked SalesOrder must NOT emit SALES_ORDER / SALES_ORDER_PAYMENT alongside GST_INVOICE / INVOICE_PAYMENT.
      3. Orphaned InvoicePayment rows (whose GstInvoice or linked Transaction was deleted) must NOT count as duplicate payments.
      4. Deleting a GstInvoice via /db/delete cascades InvoicePayment & Transaction cleanup cleanly.
    """
    h1 = fp_env["h1"]
    db = _FpSessionLocal()
    try:
        # Ensure initial period exists or look up p1
        p1_list = client.get("/financial-periods", headers=h1).json()
        if not p1_list:
            cp_res = client.post(
                "/financial-periods",
                json={"name": "FY 2026-27", "start_date": "2026-04-01", "end_date": "2027-03-31", "is_initial": True},
                headers=h1,
            )
            assert cp_res.status_code in (200, 201), cp_res.text
            p1_list = client.get("/financial-periods", headers=h1).json()
        p1_id = p1_list[0]["id"]

        c_real = models.Client(company_id=9201, id=9505, company_name="Mani Elumathur")
        c_collider = models.Client(company_id=9201, id=9516, company_name="Velan Kongu Traders")
        db.add_all([c_real, c_collider])
        db.flush()

        # GstCustomer id=9516 collides with Client id=9516 but belongs by name to Mani Elumathur!
        gc_real = models.GstCustomer(company_id=9201, id=9516, name_board="Mani Elumathur")
        db.add(gc_real)
        db.flush()

        so = models.Invoice(
            company_id=9201, id=9524, client_id=9505, date=datetime(2026, 12, 13),
            payment_date="2026-12-13", total_amount=43624.0, paid_amount=43624.0, payment_status="Paid"
        )
        gi = models.GstInvoice(
            company_id=9201, id=9530, sale_id=9524, invoice_no="INV/TEST/0005",
            date="2026-12-13", customer_id=9516, grand_total=43624.0, paid_amount=43624.0, status="Paid"
        )
        tx = models.Transaction(
            company_id=9201, id=9599, txn_date="2026-12-14", txn_type="Credit",
            module="Sales", amount=43624.0, payment_account="HDFC Current",
            source_module="GST_INVOICE", source_record_id=9530, description="Receipt INV/TEST/0005"
        )
        db.add_all([so, gi, tx])
        db.flush()

        ip_valid = models.InvoicePayment(
            company_id=9201, invoice_type="gst_invoice", invoice_id=9530, source_order_id=9524,
            party_type="client", party_id=9505, invoice_no="INV/TEST/0005",
            payment_date="2026-12-14", amount=43624.0, discount_amount=0.0,
            payment_account="HDFC Current", payment_mode="Bank", ledger_transaction_id=9599,
        )
        # Orphaned payment pointing to deleted gst_invoice #9523 & deleted tx #9528
        ip_orphan = models.InvoicePayment(
            company_id=9201, invoice_type="gst_invoice", invoice_id=9523,
            party_type="client", party_id=9505, invoice_no="INV/ORPHAN/1",
            payment_date="2026-12-03", amount=22675.0, discount_amount=5.0,
            payment_account="HDFC Current", payment_mode="Bank", ledger_transaction_id=9528,
        )
        db.add_all([ip_valid, ip_orphan])

        # Also create an un-invoiced Sales Order WITH an InvoicePayment row -> must not double count paid_amount!
        so_only = models.Invoice(
            company_id=9201, id=9525, client_id=9516, date=datetime(2026, 12, 15),
            payment_date="2026-12-15", total_amount=10000.0, paid_amount=4000.0, payment_status="Partially Paid"
        )
        db.add(so_only)
        db.flush()
        db.add(models.InvoicePayment(
            company_id=9201, invoice_type="sales_order", invoice_id=9525, source_order_id=9525,
            party_type="client", party_id=9516, invoice_no="SO-9525",
            payment_date="2026-12-15", amount=4000.0, discount_amount=0.0,
            payment_account="HDFC Current", payment_mode="Bank",
        ))
        db.commit()
    finally:
        db.close()

    res = client.get(f"/financial-periods/{p1_id}/balances?entity_type=client", headers=h1)
    assert res.status_code == 200, res.text
    by_id = {i["entity_id"]: i for i in res.json()["items"]}

    # Mani Elumathur: +43624 (GST_INVOICE#9530) - 43624 (INVOICE_PAYMENT) = 0.0 (no double SO payment, no orphan)
    assert by_id[9505]["total_increases"] == 43624.0
    assert by_id[9505]["total_decreases"] == 43624.0
    assert by_id[9505]["closing_balance"] == 0.0

    # Velan Kongu Traders (#9516): ONLY his own SO #9525 (+10000 - 4000 = 6000 Dr), NOT #9505's GST invoice!
    assert by_id[9516]["total_increases"] == 10000.0
    assert by_id[9516]["total_decreases"] == 4000.0
    assert by_id[9516]["closing_balance"] == 6000.0
    assert by_id[9516]["closing_direction"] == "debit"

    # Test cascading cleanup when deleting GstInvoice via /sync/delete
    del_res = client.post("/sync/delete", json={"table": "gst_invoices", "where": "id = ?", "where_args": [9530]}, headers=h1)
    assert del_res.status_code == 200, del_res.text
    db_chk = _FpSessionLocal()
    try:
        assert db_chk.query(models.InvoicePayment).filter(models.InvoicePayment.invoice_id == 9530).count() == 0
        assert db_chk.query(models.Transaction).filter(models.Transaction.id == 9599).count() == 0
    finally:
        db_chk.close()


