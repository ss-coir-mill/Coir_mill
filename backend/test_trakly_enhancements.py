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
os.environ.setdefault("ENV", "testing")
os.environ.setdefault("ALLOW_SQLITE", "1")
os.environ.setdefault("DATABASE_URL", "sqlite:///./.pytest_trakly_env_stub.db")
os.environ.setdefault("SECRET_KEY", "pytest_trakly_test_secret")

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from services.financial_period_service import ensure_financial_period_tables
from services.invoice_payment_service import ensure_payment_management_schema
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_trakly_enhancements.db"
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
def trakly_env():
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

        org1 = models.Organization(organization_id=9801, org_name="Trakly Primary Org", code="TPO1", is_active=True)
        org2 = models.Organization(organization_id=9802, org_name="Trakly Other Org", code="TPO2", is_active=True)
        db.add_all([org1, org2])
        db.commit()

        comp1 = models.Company(
            id=9811,
            name="Trakly Mill One",
            code="TM1",
            address="Coimbatore",
            gst="33TRKM1234A1Z1",
            organization_id=9801,
            status="Active",
            is_active=True,
        )
        comp2 = models.Company(
            id=9812,
            name="Trakly Foreign Co",
            code="TF1",
            address="Chennai",
            gst="33TRKF1234A1Z2",
            organization_id=9802,
            status="Active",
            is_active=True,
        )
        db.add_all([comp1, comp2])
        db.commit()

        def _make_user(uid, username, role, org_id, comp_id, is_global=False):
            u = models.User(
                id=uid,
                username=username,
                name=username.title(),
                hashed_password=auth.get_password_hash("Pass@123"),
                role=role,
                organization_id=org_id,
                company_id=comp_id,
                is_global_admin=is_global,
                is_active=True,
            )
            db.add(u)
            return u

        _make_user(9901, "super_trakly", "SuperAdmin", None, None, is_global=True)
        _make_user(9902, "org_admin_trakly", "OrgAdmin", 9801, None, is_global=False)
        _make_user(9903, "child_mgr_1", "Manager", 9801, 9811)
        _make_user(9904, "child_sup_2", "Supervisor", 9801, 9811)
        _make_user(9905, "child_staff_3", "User", 9801, 9811)
        _make_user(9906, "child_readonly_4", "ReadOnly", 9801, 9811)
        _make_user(9907, "child_admin_5", "Admin", 9801, 9811)
        _make_user(9908, "child_org_only_6", "User", 9801, None)
        _make_user(9909, "foreign_user_org2", "User", 9802, 9812)
        db.commit()

        cash_acc = models.Account(company_id=9811, name="Cash Main", type="Cash", opening_balance=100000.0, current_balance=100000.0, active=1)
        bank_acc = models.Account(company_id=9811, name="HDFC Bank", type="Bank", opening_balance=200000.0, current_balance=200000.0, active=1)
        db.add_all([cash_acc, bank_acc])
        db.commit()
        db.refresh(cash_acc)
        db.refresh(bank_acc)

        emp = models.Employee(
            id=9851,
            company_id=9811,
            name="Karthik Raja",
            designation="Spinner",
            wage_type="Daily",
            wage_rate=1000.0,
            daily_working_hours=8.0,
            is_active=True,
        )
        db.add(emp)
        db.commit()

        yield {
            "company_id": 9811,
            "emp_id": 9851,
            "cash_id": cash_acc.id,
            "bank_id": bank_acc.id,
            "super_hdr": {"Authorization": f"Bearer {auth.create_access_token({'sub': 'super_trakly'})}", "X-Company-ID": "9811"},
            "org_hdr": {"Authorization": f"Bearer {auth.create_access_token({'sub': 'org_admin_trakly'})}", "X-Company-ID": "9811"},
            "comp_mgr_hdr": {"Authorization": f"Bearer {auth.create_access_token({'sub': 'child_mgr_1'})}", "X-Company-ID": "9811"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()
        if prev_tenant is not None:
            app.dependency_overrides[get_tenant_db] = prev_tenant
        if prev_reg is not None:
            app.dependency_overrides[get_registry_db] = prev_reg
        if prev_db is not None:
            app.dependency_overrides[database.get_db] = prev_db
        _engine.dispose()
        if SCRATCH_DB.exists():
            SCRATCH_DB.unlink()


def test_trakly_api_health_branding(trakly_env):
    r_root = client.get("/api")
    assert r_root.status_code == 200
    assert r_root.json()["message"] == "Welcome to the Trakly API"

    r_health = client.get("/health")
    assert r_health.status_code == 200
    body = r_health.json()
    assert body["status"] == "healthy"
    assert body["service"] == "Trakly API"


def test_read_users_returns_all_eligible_child_users(trakly_env):
    res_org = client.get("/auth/users", headers=trakly_env["org_hdr"])
    assert res_org.status_code == 200
    org_usernames = {u["username"] for u in res_org.json()}
    assert {
        "child_mgr_1",
        "child_sup_2",
        "child_staff_3",
        "child_readonly_4",
        "child_admin_5",
        "child_org_only_6",
    }.issubset(org_usernames)
    assert "super_trakly" not in org_usernames
    assert "foreign_user_org2" not in org_usernames

    res_comp = client.get("/auth/users", headers=trakly_env["comp_mgr_hdr"])
    assert res_comp.status_code == 200
    comp_usernames = {u["username"] for u in res_comp.json()}
    assert {
        "child_mgr_1",
        "child_sup_2",
        "child_staff_3",
        "child_readonly_4",
        "child_admin_5",
    }.issubset(comp_usernames)
    assert "org_admin_trakly" not in comp_usernames
    assert "super_trakly" not in comp_usernames
    assert "foreign_user_org2" not in comp_usernames


def test_excess_payroll_payment_allocates_advance_and_repayment_reduces_balance(trakly_env):
    db = _SessionLocal()
    try:
        payroll = models.Payroll(
            company_id=trakly_env["company_id"],
            employee_id=trakly_env["emp_id"],
            from_date="2026-12-01",
            to_date="2026-12-15",
            create_date="2026-12-16",
            wage_type="Daily",
            wage_rate=1000.0,
            payable_days=15.0,
            attendance_salary=15000.0,
            jobwork_salary=0.0,
            gross_salary=15000.0,
            allowances=0.0,
            deductions=0.0,
            advance_received=0.0,
            advance_deduction=0.0,
            net_salary=15000.0,
            paid_amount=0.0,
            balance=15000.0,
            status="Unpaid",
        )
        db.add(payroll)
        db.commit()
        db.refresh(payroll)
        pid = payroll.id
    finally:
        db.close()

    # Pay ₹18,000 against ₹15,000 Net Salary split across Cash ₹10,000 + Bank ₹8,000
    pay_payload = {
        "advance_deduction": 0.0,
        "paid_amount": 18000.0,
        "payment_date": "2026-12-16",
        "net_salary": 15000.0,
        "payment_splits": [
            {
                "payment_account_id": trakly_env["cash_id"],
                "payment_account": "Cash Main",
                "payment_mode": "Cash",
                "amount": 10000.0,
                "reference_no": "SAL-100",
            },
            {
                "payment_account_id": trakly_env["bank_id"],
                "payment_account": "HDFC Bank",
                "payment_mode": "Bank Transfer",
                "amount": 8000.0,
                "reference_no": "SAL-101",
            },
        ],
    }
    r1 = client.post(f"/hr/payroll/{pid}/payment", json=pay_payload, headers=trakly_env["super_hdr"])
    assert r1.status_code == 200, r1.text
    p1 = r1.json()
    assert p1["status"] == "Paid"
    assert float(p1["paid_amount"]) == pytest.approx(15000.0)
    assert float(p1["balance"]) == pytest.approx(0.0)
    bd1 = json.loads(p1["calculation_breakdown"])
    assert float(bd1["salary_paid_amount"]) == pytest.approx(15000.0)
    assert float(bd1["excess_advance_amount"]) == pytest.approx(3000.0)
    assert float(bd1["total_cash_paid"]) == pytest.approx(18000.0)
    assert bd1["excess_advance_wage_id"] is not None

    # Re-submitting identical payment does NOT duplicate Advance or Daily Ledger transactions
    r_retry = client.post(f"/hr/payroll/{pid}/payment", json=pay_payload, headers=trakly_env["super_hdr"])
    assert r_retry.status_code == 200

    db = _SessionLocal()
    try:
        adv_wages = db.query(models.WageRecord).filter(
            models.WageRecord.employee_id == trakly_env["emp_id"],
            models.WageRecord.description == "Advance",
            models.WageRecord.payroll_id == pid,
        ).all()
        assert len(adv_wages) == 1
        assert float(adv_wages[0].amount) == pytest.approx(3000.0)

        sal_txns = db.query(models.Transaction).filter(
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.source_record_id == pid,
            models.Transaction.source_transaction_type == "PAYROLL_PAYMENT",
        ).all()
        adv_txns = db.query(models.Transaction).filter(
            models.Transaction.source_module == "HR_PAYROLL",
            models.Transaction.related_record_id == pid,
            models.Transaction.source_transaction_type == "EMPLOYEE_ADVANCE",
        ).all()
        assert round(sum(t.amount for t in sal_txns), 2) == pytest.approx(15000.0)
        assert len(adv_txns) == 1
        assert round(float(adv_txns[0].amount), 2) == pytest.approx(3000.0)
        assert sal_txns[0].reference != adv_txns[0].reference
    finally:
        db.close()

    # Check Employee Advance Ledger shows ₹3,000 outstanding
    adv_ledger_res = client.get(
        f"/hr/employees/{trakly_env['emp_id']}/advance-ledger",
        headers=trakly_env["super_hdr"],
    )
    assert adv_ledger_res.status_code == 200
    assert float(adv_ledger_res.json()["current_advance_balance"]) == pytest.approx(3000.0)

    # Employee repays ₹1,200 via General Income Transaction -> MUST reduce Advance Balance to ₹1,800
    repay_res = client.post(
        "/ledger/multi-transactions",
        json={
            "txn_date": "2026-12-18",
            "txn_type": "Credit",
            "module": "General",
            "category": "Advance Repayment",
            "description": "Employee Advance Repayment",
            "party_type": "employee",
            "party_id": trakly_env["emp_id"],
            "amount": 1200.0,
            "payment_account_id": trakly_env["cash_id"],
            "payment_account": "Cash Main",
            "payment_mode": "Cash",
        },
        headers=trakly_env["super_hdr"],
    )
    assert repay_res.status_code in (200, 201), repay_res.text

    adv_ledger_after_repay = client.get(
        f"/hr/employees/{trakly_env['emp_id']}/advance-ledger",
        headers=trakly_env["super_hdr"],
    )
    assert adv_ledger_after_repay.status_code == 200
    assert float(adv_ledger_after_repay.json()["current_advance_balance"]) == pytest.approx(1800.0)

    # Second payroll deducts remaining ₹1,800 advance -> Advance Balance reaches ₹0.00
    db = _SessionLocal()
    try:
        payroll2 = models.Payroll(
            company_id=trakly_env["company_id"],
            employee_id=trakly_env["emp_id"],
            from_date="2026-12-16",
            to_date="2026-12-28",
            create_date="2026-12-28",
            wage_type="Daily",
            wage_rate=1000.0,
            payable_days=10.0,
            attendance_salary=10000.0,
            jobwork_salary=0.0,
            gross_salary=10000.0,
            allowances=0.0,
            deductions=0.0,
            advance_received=0.0,
            advance_deduction=0.0,
            net_salary=10000.0,
            paid_amount=0.0,
            balance=10000.0,
            status="Unpaid",
        )
        db.add(payroll2)
        db.commit()
        db.refresh(payroll2)
        pid2 = payroll2.id
    finally:
        db.close()

    r2 = client.post(
        f"/hr/payroll/{pid2}/payment",
        json={
            "advance_deduction": 1800.0,
            "paid_amount": 8200.0,
            "payment_date": "2026-12-28",
            "net_salary": 8200.0,
            "payment_account_id": trakly_env["cash_id"],
            "payment_account": "Cash Main",
            "payment_mode": "Cash",
        },
        headers=trakly_env["super_hdr"],
    )
    assert r2.status_code == 200, r2.text

    adv_ledger_final = client.get(
        f"/hr/employees/{trakly_env['emp_id']}/advance-ledger",
        headers=trakly_env["super_hdr"],
    )
    assert adv_ledger_final.status_code == 200
    assert float(adv_ledger_final.json()["current_advance_balance"]) == pytest.approx(0.0)

    # Deleting settlement on payroll #1 removes the ₹3,000 excess advance cleanly
    del_res = client.delete(f"/hr/payroll/{pid}/payment", headers=trakly_env["super_hdr"])
    assert del_res.status_code == 200, del_res.text
    db = _SessionLocal()
    try:
        remaining_excess = db.query(models.WageRecord).filter(
            models.WageRecord.employee_id == trakly_env["emp_id"],
            models.WageRecord.description == "Advance",
            models.WageRecord.payroll_id == pid,
        ).count()
        assert remaining_excess == 0
    finally:
        db.close()
