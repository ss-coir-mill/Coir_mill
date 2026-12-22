import datetime
import json
import os
import sys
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
from services.invoice_payment_service import ensure_payment_management_schema
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_multi_payment_carry_forward.db"
_engine = create_engine(
    f"sqlite:///{SCRATCH_DB.as_posix()}",
    connect_args={"check_same_thread": False},
)
_SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_engine)
client = TestClient(app)


def _get_db():
    db = _SessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture(scope="module")
def mp_env():
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)
    prev_db = app.dependency_overrides.get(database.get_db)

    app.dependency_overrides[get_tenant_db] = _get_db
    app.dependency_overrides[get_registry_db] = _get_db
    app.dependency_overrides[database.get_db] = _get_db

    if SCRATCH_DB.exists():
        _engine.dispose()
        SCRATCH_DB.unlink()

    models.Base.metadata.create_all(bind=_engine)
    db = _SessionLocal()
    try:
        ensure_financial_period_tables(db)
        ensure_payment_management_schema(db)
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9701, org_name="MP Test Org", code="MPTO", is_active=True)
        db.add(org)
        db.commit()

        comp1 = models.Company(
            id=9711,
            name="SS Coir Mill Alpha",
            code="SCA",
            address="Coimbatore",
            gst="33MPCA1234A1Z1",
            organization_id=9701,
            status="Active",
            is_active=True,
        )
        comp2 = models.Company(
            id=9712,
            name="SS Coir Mill Beta",
            code="SCB",
            address="Pollachi",
            gst="33MPCB1234A1Z2",
            organization_id=9701,
            status="Active",
            is_active=True,
        )
        db.add_all([comp1, comp2])
        db.commit()

        role = models.Role(
            name="MP Full Admin",
            code="MP_ADMIN",
            scope="company",
            organization_id=9701,
            is_active=True,
            status="Active",
        )
        db.add(role)
        db.commit()
        db.refresh(role)

        for p in db.query(models.Permission).all():
            if (p.scope or "").lower() != "system":
                db.add(models.RolePermission(role_id=role.id, permission_id=p.id))
        db.commit()

        user = models.User(
            username="mp_admin",
            hashed_password=auth.get_password_hash("TestPass123!"),
            role="company_admin",
            organization_id=9701,
            company_id=9711,
            is_active=True,
            status="Active",
        )
        db.add(user)
        db.commit()
        db.refresh(user)

        db.add_all([
            models.UserRole(user_id=user.id, role_id=role.id, organization_id=9701, company_id=9711, is_active=True),
            models.UserRole(user_id=user.id, role_id=role.id, organization_id=9701, company_id=9712, is_active=True),
        ])
        db.commit()

        cash_acc = models.Account(
            company_id=9711,
            name="Cash Account",
            type="Cash",
            opening_balance=100000.0,
            current_balance=100000.0,
            active=1,
        )
        bank1_acc = models.Account(
            company_id=9711,
            name="SBI Bank Account",
            type="Bank",
            opening_balance=100000.0,
            current_balance=100000.0,
            active=1,
        )
        bank2_acc = models.Account(
            company_id=9711,
            name="HDFC Bank Account",
            type="Bank",
            opening_balance=100000.0,
            current_balance=100000.0,
            active=1,
        )
        target_bank_acc = models.Account(
            company_id=9712,
            name="Beta HDFC Receiving",
            type="Bank",
            opening_balance=50000.0,
            current_balance=50000.0,
            active=1,
        )
        db.add_all([cash_acc, bank1_acc, bank2_acc, target_bank_acc])
        db.commit()
        for acc in (cash_acc, bank1_acc, bank2_acc, target_bank_acc):
            db.refresh(acc)

        fp = models.FinancialPeriod(
            company_id=9711,
            name="FY 2026-27",
            start_date="2026-04-01",
            end_date="2027-03-31",
            status="Open",
            is_initial=True,
        )
        fp2 = models.FinancialPeriod(
            company_id=9712,
            name="FY 2026-27",
            start_date="2026-04-01",
            end_date="2027-03-31",
            status="Open",
            is_initial=True,
        )
        db.add_all([fp, fp2])
        db.commit()

        token = auth.create_access_token({"sub": "mp_admin"})
        headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "9711"}

        yield {
            "db": db,
            "user": user,
            "comp1": comp1,
            "comp2": comp2,
            "cash": cash_acc,
            "bank1": bank1_acc,
            "bank2": bank2_acc,
            "target_bank": target_bank_acc,
            "headers": headers,
        }
    finally:
        db.close()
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
        _engine.dispose()
        if SCRATCH_DB.exists():
            SCRATCH_DB.unlink()


def _acc_bal(db, acc_id: int) -> float:
    db.expire_all()
    acc = db.query(models.Account).filter(models.Account.id == acc_id).first()
    return round(float(acc.current_balance or 0.0), 2)


def test_employee_advance_multi_split_create_edit_delete(mp_env):
    db = mp_env["db"]
    headers = mp_env["headers"]
    cash_id = mp_env["cash"].id
    bank1_id = mp_env["bank1"].id
    bank2_id = mp_env["bank2"].id

    emp = models.Employee(
        company_id=9711,
        name="Raja Split Advance",
        wage_type="Daily",
        wage_rate=500.0,
        is_active=True,
    )
    db.add(emp)
    db.commit()
    db.refresh(emp)

    b_cash_0 = _acc_bal(db, cash_id)
    b_bank1_0 = _acc_bal(db, bank1_id)
    b_bank2_0 = _acc_bal(db, bank2_id)

    # Mismatched splits should fail cleanly with 400
    bad_res = client.post(
        f"/hr/employees/{emp.id}/advance",
        headers=headers,
        json={
            "amount": 8000.0,
            "date": "2026-10-05",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "Bank Transfer"},
            ],
        },
    )
    assert bad_res.status_code == 400

    # Valid 3-account split: Cash 1000 + Bank1 2000 + Bank2 5000 = 8000
    res = client.post(
        f"/hr/employees/{emp.id}/advance",
        headers=headers,
        json={
            "amount": 8000.0,
            "date": "2026-10-05",
            "remarks": "Festival split advance",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "UPI", "reference_no": "UPI-101"},
                {"payment_account_id": bank2_id, "amount": 5000.0, "payment_mode": "NEFT", "reference_no": "NEFT-202"},
            ],
        },
    )
    assert res.status_code == 200, res.text
    adv = res.json()
    wage_id = adv["id"]
    assert adv["amount"] == 8000.0

    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 1000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 2000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0 - 5000.0)

    txns = (
        db.query(models.Transaction)
        .filter(
            models.Transaction.company_id == 9711,
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == wage_id,
            models.Transaction.source_section == "EMPLOYEE_ACCOUNT_LEDGER",
        )
        .all()
    )
    assert len(txns) == 3
    assert len(json.loads(txns[0].detail)["payment_splits"]) == 3

    # Edit advance to 2 splits totaling 4000 (Cash 500 + Bank1 3500; Bank2 removed!)
    edit_res = client.put(
        f"/hr/advances/{wage_id}",
        headers=headers,
        json={
            "amount": 4000.0,
            "date": "2026-10-06",
            "remarks": "Revised split advance",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 500.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 3500.0, "payment_mode": "Bank Transfer"},
            ],
        },
    )
    assert edit_res.status_code == 200, edit_res.text
    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 500.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 3500.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0)

    # Delete advance -> all accounts restored cleanly
    del_res = client.delete(f"/hr/advances/{wage_id}", headers=headers)
    assert del_res.status_code == 200, del_res.text
    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0)


def test_payroll_carry_forward_and_multi_split_settlement(mp_env):
    db = mp_env["db"]
    headers = mp_env["headers"]
    cash_id = mp_env["cash"].id
    bank1_id = mp_env["bank1"].id

    emp = models.Employee(
        company_id=9711,
        name="Karthik CarryForward",
        wage_type="Daily",
        wage_rate=500.0,
        is_active=True,
    )
    db.add(emp)
    db.commit()
    db.refresh(emp)

    # Period 1: 2026-10-01 to 2026-10-20 => 20 Present days => Rs.10,000
    for day in range(1, 21):
        db.add(
            models.Attendance(
                company_id=9711,
                employee_id=emp.id,
                date=datetime.date(2026, 10, day),
                status="Present",
            )
        )
    # Period 2: 2026-11-01 to 2026-11-10 => 10 Present days => Rs.5,000
    for day in range(1, 11):
        db.add(
            models.Attendance(
                company_id=9711,
                employee_id=emp.id,
                date=datetime.date(2026, 11, day),
                status="Present",
            )
        )
    # Period 3: 2026-12-01 to 2026-12-04 => 4 Present days => Rs.2,000
    for day in range(1, 5):
        db.add(
            models.Attendance(
                company_id=9711,
                employee_id=emp.id,
                date=datetime.date(2026, 12, day),
                status="Present",
            )
        )
    db.commit()

    # Calculate Period 1
    p1_res = client.post(
        "/hr/payroll/calculate",
        headers=headers,
        json={"from_date": "2026-10-01", "to_date": "2026-10-20"},
    )
    assert p1_res.status_code == 200, p1_res.text
    p1 = [r for r in p1_res.json() if r["employee_id"] == emp.id][0]
    assert p1["gross_salary"] == pytest.approx(10000.0)
    assert p1["balance"] == pytest.approx(10000.0)

    # Partial payment Rs.6,000 on Period 1 => remaining balance Rs.4,000
    pay1 = client.post(
        f"/hr/payroll/{p1['id']}/payment",
        headers=headers,
        json={
            "paid_amount": 6000.0,
            "payment_date": "2026-10-22",
            "payment_account_id": cash_id,
            "payment_account": "Cash Account",
        },
    )
    assert pay1.status_code == 200, pay1.text
    assert pay1.json()["balance"] == pytest.approx(4000.0)
    assert pay1.json()["status"] == "Partial"

    # Preview Period 2: must show current_period_gross_salary=5000 AND previous_balance=4000 separately
    prev2 = client.post(
        "/hr/payroll/preview",
        headers=headers,
        json={"from_date": "2026-11-01", "to_date": "2026-11-10"},
    )
    assert prev2.status_code == 200, prev2.text
    row2 = [r for r in prev2.json()["employees"] if r["employee_id"] == emp.id][0]
    assert row2["current_period_gross_salary"] == pytest.approx(5000.0)
    assert row2["previous_balance"] == pytest.approx(4000.0)
    assert row2["gross_salary"] == pytest.approx(9000.0)
    assert row2["net_salary"] == pytest.approx(9000.0)

    # Calculate Period 2 -> Period 1 transitions to Carried Forward cleanly once
    p2_res = client.post(
        "/hr/payroll/calculate",
        headers=headers,
        json={"from_date": "2026-11-01", "to_date": "2026-11-10"},
    )
    assert p2_res.status_code == 200, p2_res.text
    p2 = [r for r in p2_res.json() if r["employee_id"] == emp.id][0]
    assert p2["net_salary"] == pytest.approx(9000.0)
    assert p2["balance"] == pytest.approx(9000.0)

    db.expire_all()
    p1_db = db.query(models.Payroll).filter(models.Payroll.id == p1["id"]).first()
    assert p1_db.status == "Carried Forward"
    assert p1_db.balance == pytest.approx(0.0)

    # Period 3 preview: since Period 2 has balance 9000 (which includes p1's 4000) and p1 is Carried Forward,
    # Period 3 must NOT double-count Period 1's 4000 -> previous_balance must be exactly 9000!
    prev3 = client.post(
        "/hr/payroll/preview",
        headers=headers,
        json={"from_date": "2026-12-01", "to_date": "2026-12-04"},
    )
    assert prev3.status_code == 200, prev3.text
    row3 = [r for r in prev3.json()["employees"] if r["employee_id"] == emp.id][0]
    assert row3["current_period_gross_salary"] == pytest.approx(2000.0)
    assert row3["previous_balance"] == pytest.approx(9000.0)
    assert row3["gross_salary"] == pytest.approx(11000.0)

    # Pay Rs.5,500 on Period 2 using Cash 1500 + Bank1 4000 -> clears previous Rs.4,000 + Rs.1,500 of current!
    b_cash_0 = _acc_bal(db, cash_id)
    b_bank1_0 = _acc_bal(db, bank1_id)

    pay2 = client.post(
        f"/hr/payroll/{p2['id']}/payment",
        headers=headers,
        json={
            "paid_amount": 5500.0,
            "payment_date": "2026-11-12",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 1500.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 4000.0, "payment_mode": "Bank Transfer"},
            ],
        },
    )
    assert pay2.status_code == 200, pay2.text
    p2_paid = pay2.json()
    assert p2_paid["paid_amount"] == pytest.approx(5500.0)
    assert p2_paid["balance"] == pytest.approx(3500.0)
    assert p2_paid["status"] == "Partial"

    bd = json.loads(p2_paid["calculation_breakdown"])
    assert bd["previous_balance"] == pytest.approx(4000.0)
    assert bd["previous_balance_paid"] == pytest.approx(4000.0)
    assert bd["remaining_previous_balance"] == pytest.approx(0.0)
    assert bd["current_period_paid"] == pytest.approx(1500.0)
    assert bd["remaining_current_balance"] == pytest.approx(3500.0)
    assert len(bd["payment_splits"]) == 2

    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 1500.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 4000.0)

    # Deleting Period 2 must restore Period 1's carried-forward balance & status cleanly and reverse p2 account txns
    del_p2 = client.delete(f"/hr/payroll/{p2['id']}", headers=headers)
    assert del_p2.status_code == 200, del_p2.text
    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0)

    db.expire_all()
    p1_restored = db.query(models.Payroll).filter(models.Payroll.id == p1["id"]).first()
    assert p1_restored.status == "Partial"
    assert p1_restored.balance == pytest.approx(4000.0)


def test_purchase_and_sales_invoice_multi_split_payments_and_bulk(mp_env):
    db = mp_env["db"]
    headers = mp_env["headers"]
    cash_id = mp_env["cash"].id
    bank1_id = mp_env["bank1"].id
    bank2_id = mp_env["bank2"].id

    vendor = models.Vendor(company_id=9711, name="Split Vendor", state="Tamil Nadu")
    cust = models.GstCustomer(company_id=9711, name_board="Split Client", state="Tamil Nadu")
    db.add_all([vendor, cust])
    db.commit()
    db.refresh(vendor)
    db.refresh(cust)

    pinv = models.PurchaseInvoice(
        company_id=9711,
        invoice_no="PINV-MP-01",
        invoice_date="2026-10-10",
        vendor_id=vendor.id,
        grand_total=12000.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=12000.0,
        status="Unpaid",
    )
    pinv2 = models.PurchaseInvoice(
        company_id=9711,
        invoice_no="PINV-MP-02",
        invoice_date="2026-10-12",
        vendor_id=vendor.id,
        grand_total=5000.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=5000.0,
        status="Unpaid",
    )
    ginv = models.GstInvoice(
        company_id=9711,
        invoice_no="GST-MP-01",
        date="10/10/2026",
        customer_id=cust.id,
        grand_total=10000.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=10000.0,
        status="Unpaid",
    )
    db.add_all([pinv, pinv2, ginv])
    db.commit()
    for o in (pinv, pinv2, ginv):
        db.refresh(o)
    db.add_all([
        models.PurchaseInvoiceItem(company_id=9711, purchase_invoice_id=pinv.id, s_no=1, description="Coir Fibre", amount=12000.0),
        models.PurchaseInvoiceItem(company_id=9711, purchase_invoice_id=pinv2.id, s_no=1, description="Coir Yarn", amount=5000.0),
        models.GstInvoiceItem(company_id=9711, invoice_id=ginv.id, description="Coir Mat", amount=10000.0),
    ])
    db.commit()

    b_cash_0 = _acc_bal(db, cash_id)
    b_bank1_0 = _acc_bal(db, bank1_id)
    b_bank2_0 = _acc_bal(db, bank2_id)

    # 1. Purchase single invoice multi-split: Bank1 2000 + Cash 1000 + Bank2 5000 = 8000
    p_res = client.post(
        f"/inventory/purchase-invoices/{pinv.id}/payments",
        headers=headers,
        json={
            "amount": 8000.0,
            "discount_amount": 0.0,
            "payment_date": "2026-10-15",
            "payment_splits": [
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "Bank Transfer"},
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank2_id, "amount": 5000.0, "payment_mode": "NEFT"},
            ],
        },
    )
    assert p_res.status_code == 200, p_res.text
    p_data = p_res.json().get("invoice") or p_res.json()
    assert p_data["paid_amount"] == pytest.approx(8000.0)
    assert p_data["balance_amount"] == pytest.approx(4000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 2000.0)
    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 1000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0 - 5000.0)

    # 2. Purchase bulk multi-split across remaining pinv (4000) + pinv2 (5000) = 9000 using Cash 3000 + Bank1 6000
    bulk_p = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers=headers,
        json={
            "vendor_id": vendor.id,
            "total_payment_amount": 9000.0,
            "total_discount": 0.0,
            "payment_date": "2026-10-16",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 3000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 6000.0, "payment_mode": "UPI"},
            ],
        },
    )
    assert bulk_p.status_code == 200, bulk_p.text
    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 4000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 8000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0 - 5000.0)

    db.expire_all()
    assert db.query(models.PurchaseInvoice).get(pinv.id).status == "Paid"
    assert db.query(models.PurchaseInvoice).get(pinv2.id).status == "Paid"

    # 3. Sales invoice multi-split: Cash 1000 + Bank1 2000 + Bank2 5000 = 8000
    c_cash_before = _acc_bal(db, cash_id)
    c_bank1_before = _acc_bal(db, bank1_id)
    c_bank2_before = _acc_bal(db, bank2_id)

    s_res = client.post(
        f"/sales/gst-invoices/{ginv.id}/payments",
        headers=headers,
        json={
            "amount": 8000.0,
            "discount_amount": 0.0,
            "payment_date": "2026-10-17",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "UPI"},
                {"payment_account_id": bank2_id, "amount": 5000.0, "payment_mode": "RTGS"},
            ],
        },
    )
    assert s_res.status_code == 200, s_res.text
    s_data = s_res.json().get("invoice") or s_res.json()
    assert s_data["paid_amount"] == pytest.approx(8000.0)
    assert s_data["balance_amount"] == pytest.approx(2000.0)
    assert _acc_bal(db, cash_id) == pytest.approx(c_cash_before + 1000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(c_bank1_before + 2000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(c_bank2_before + 5000.0)


def test_general_multi_split_and_intercompany_multi_source_transfer(mp_env):
    db = mp_env["db"]
    headers = mp_env["headers"]
    cash_id = mp_env["cash"].id
    bank1_id = mp_env["bank1"].id
    bank2_id = mp_env["bank2"].id
    target_bank_id = mp_env["target_bank"].id

    b_cash_0 = _acc_bal(db, cash_id)
    b_bank1_0 = _acc_bal(db, bank1_id)
    b_bank2_0 = _acc_bal(db, bank2_id)
    b_tgt_0 = _acc_bal(db, target_bank_id)

    # 1. Create General Multi-Split Transaction: Cash 1000 + Bank1 2000 + Bank2 5000 = 8000
    g_res = client.post(
        "/ledger/multi-transactions",
        headers=headers,
        json={
            "txn_date": "2026-10-18",
            "txn_type": "Debit",
            "module": "General",
            "category": "Office Expense",
            "description": "Multi-account utility settlement",
            "remarks": "Split across 3 accounts",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "UPI"},
                {"payment_account_id": bank2_id, "amount": 5000.0, "payment_mode": "NEFT"},
            ],
        },
    )
    assert g_res.status_code == 200, g_res.text
    grp = g_res.json()
    src_id = grp["source_record_id"]
    assert grp["total_amount"] == pytest.approx(8000.0)
    assert len(grp["payment_splits"]) == 3

    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 1000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 2000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0 - 5000.0)

    # Fetch group
    get_res = client.get(f"/ledger/multi-transactions/{src_id}?source_module=GENERAL", headers=headers)
    assert get_res.status_code == 200, get_res.text
    assert get_res.json()["total_amount"] == pytest.approx(8000.0)

    # Update group to 2 splits totaling 3500 (Cash 500 + Bank1 3000)
    put_res = client.put(
        f"/ledger/multi-transactions/{src_id}",
        headers=headers,
        json={
            "txn_date": "2026-10-19",
            "txn_type": "Debit",
            "module": "General",
            "category": "Office Expense",
            "description": "Updated multi-account utility",
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 500.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 3000.0, "payment_mode": "Bank Transfer"},
            ],
        },
    )
    assert put_res.status_code == 200, put_res.text
    assert _acc_bal(db, cash_id) == pytest.approx(b_cash_0 - 500.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(b_bank1_0 - 3000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(b_bank2_0)

    # 2. Inter-company Multi-Source Transfer: Cash 1000 + Bank1 2000 -> Beta HDFC Receiving +3000
    c_cash_pre = _acc_bal(db, cash_id)
    c_bank1_pre = _acc_bal(db, bank1_id)

    ic_res = client.post(
        "/ledger/intercompany/transfer",
        headers=headers,
        json={
            "target_company_id": 9712,
            "target_account_id": target_bank_id,
            "amount": 3000.0,
            "txn_date": "2026-10-20",
            "notes": "Multi-source fund transfer",
            "source_splits": [
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "NEFT"},
            ],
            "target_payment_mode": "RTGS",
            "target_splits": [
                {"payment_account_id": target_bank_id, "amount": 3000.0, "payment_mode": "RTGS"},
            ],
        },
    )
    assert ic_res.status_code == 200, ic_res.text
    ic_data = ic_res.json()
    assert ic_data["amount"] == pytest.approx(3000.0)
    assert ic_data["source_payment_mode"] == "Cash, NEFT"
    assert ic_data["target_payment_mode"] == "RTGS"
    assert len(ic_data["target_splits"]) == 1
    assert ic_data["target_splits"][0]["payment_mode"] == "RTGS"
    assert _acc_bal(db, cash_id) == pytest.approx(c_cash_pre - 1000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(c_bank1_pre - 2000.0)
    assert _acc_bal(db, target_bank_id) == pytest.approx(b_tgt_0 + 3000.0)


def test_job_work_type_and_entry_remarks_replication(mp_env):
    db = mp_env["db"]
    headers = mp_env["headers"]

    emp = models.Employee(
        company_id=9711,
        name="Velu JobWork",
        wage_type="Daily",
        wage_rate=400.0,
        is_active=True,
    )
    db.add(emp)
    db.commit()
    db.refresh(emp)

    # 1. Add Job Work Type with default multi-line remarks via /sync/insert
    jt_res = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "job_types",
            "values": {
                "company_id": 9711,
                "name": "Coir Baling",
                "remarks": "35kg standard bundle\nCheck moisture",
            },
        },
    )
    assert jt_res.status_code == 200, jt_res.text

    jt_q = client.post(
        "/sync/query",
        headers=headers,
        json={"table": "job_types", "where": "name = ?", "where_args": ["Coir Baling"]},
    )
    assert jt_q.status_code == 200, jt_q.text
    jt_rows = jt_q.json()
    assert len(jt_rows) == 1
    assert jt_rows[0]["remarks"] == "35kg standard bundle\nCheck moisture"

    # 2. Insert Job Work Entry and linked split WageRecord carrying remarks
    jw_remark = "35kg standard bundle\nShift A urgent"
    jw_res = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "job_work_entries",
            "values": {
                "company_id": 9711,
                "job_type": "Coir Baling",
                "price_per_unit": 25.0,
                "quantity": 10.0,
                "total_amount": 250.0,
                "date": "2026-10-15",
                "employee_ids": str(emp.id),
                "employee_names": emp.name,
                "share_per_employee": 250.0,
                "remarks": jw_remark,
            },
        },
    )
    assert jw_res.status_code == 200, jw_res.text

    wr_res = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "wage_records",
            "values": {
                "company_id": 9711,
                "employee_id": emp.id,
                "date": "2026-10-15",
                "description": "Job Work: Coir Baling (10.0 units @ 25.0)",
                "amount": 250.0,
                "is_paid": 0,
                "payroll_id": 0,
                "remarks": jw_remark,
            },
        },
    )
    assert wr_res.status_code == 200, wr_res.text

    # 3. Verify remarks replicate into Employee Report (both job_works and salary_wages)
    rep_res = client.get(f"/hr/employees/{emp.id}/report", headers=headers)
    assert rep_res.status_code == 200, rep_res.text
    rep = rep_res.json()
    assert len(rep["job_works"]) == 1
    assert rep["job_works"][0]["remarks"] == jw_remark
    assert len(rep["salary_wages"]) == 1
    assert rep["salary_wages"][0]["remarks"] == jw_remark


def test_orphaned_carried_forward_payroll_recovery_and_relink(mp_env):
    """
    Reproduces live DB case where an older payroll row was marked 'Carried Forward'
    with balance=0.0 and missing metadata (target payroll deleted prior to reversible tracking).
    Verifies next payroll creation recovers its unpaid balance once and links it cleanly.
    """
    import json

    db = mp_env["db"]
    headers = mp_env["headers"]

    emp = models.Employee(
        company_id=9711,
        name="Durga Orphan Test",
        wage_type="Daily",
        wage_rate=400.0,
        daily_working_hours=8.5,
        is_active=True,
    )
    db.add(emp)
    db.commit()
    db.refresh(emp)

    # Simulate orphaned Carried Forward payroll row (status='Carried Forward', balance=0.0, net_salary=235.5)
    orphan_p = models.Payroll(
        company_id=9711,
        employee_id=emp.id,
        from_date="2026-12-08",
        to_date="2026-12-14",
        create_date="2026-12-16",
        wage_type="Daily",
        wage_rate=400.0,
        base_wage=400.0,
        attendance_salary=235.5,
        jobwork_salary=0.0,
        gross_salary=235.5,
        allowances=0.0,
        deductions=0.0,
        advance_received=0.0,
        advance_deduction=0.0,
        net_salary=235.5,
        paid_amount=0.0,
        balance=0.0,
        status="Carried Forward",
        permission_deduction=164.5,
        calculation_breakdown=json.dumps({"previous_balance": 0.0}),
    )
    db.add(orphan_p)
    db.commit()
    db.refresh(orphan_p)

    # Create next payroll with zero new attendance -> must still recover 235.5!
    calc_res = client.post(
        "/hr/payroll/calculate",
        headers=headers,
        json={
            "from_date": "2026-12-15",
            "to_date": "2026-12-21",
            "employee_ids": [emp.id],
        },
    )
    assert calc_res.status_code == 200, calc_res.text
    rows = calc_res.json()
    assert len(rows) == 1
    p_next = rows[0]
    bd_next = json.loads(p_next["calculation_breakdown"])
    assert bd_next["previous_balance"] == pytest.approx(235.5)
    assert p_next["net_salary"] >= 235.5

    db.refresh(orphan_p)
    orphan_bd = json.loads(orphan_p.calculation_breakdown)
    assert orphan_p.status == "Carried Forward"
    assert orphan_bd["carried_to_payroll_id"] == p_next["id"]
    assert orphan_bd["carried_original_balance"] == pytest.approx(235.5)
    assert orphan_bd["carried_original_status"] == "Unpaid"

    # Deleting the new payroll cleanly restores the previously orphaned row to Unpaid with balance=235.5
    del_res = client.delete(f"/hr/payroll/{p_next['id']}", headers=headers)
    assert del_res.status_code == 200, del_res.text
    db.refresh(orphan_p)
    assert orphan_p.status == "Unpaid"
    assert orphan_p.balance == pytest.approx(235.5)
