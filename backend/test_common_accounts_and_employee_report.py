from datetime import datetime
import json
import os
from pathlib import Path
import sys

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_COMMON_HR_REPORT_DB",
        Path(__file__).parent / ".pytest_common_hr_report.db",
    )
)
os.environ["DATABASE_URL"] = f"sqlite:///{SCRATCH_DB.as_posix()}"
os.environ["ALLOW_SQLITE"] = "1"
os.environ["ENV"] = "testing"

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(app)


@pytest.fixture(scope="module")
def env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.Transaction,
            models.Payroll,
            models.WageRecord,
            models.Attendance,
            models.JobWorkEntrie,
            models.Employee,
            models.Account,
            models.UserRole,
            models.RolePermission,
            models.Role,
            models.User,
            models.Company,
            models.Organization,
        ):
            db.query(tbl).delete()
        db.commit()

        org_1 = models.Organization(organization_id=8101, org_name="Omega Group", code="OMG", is_active=True)
        org_2 = models.Organization(organization_id=8102, org_name="Other Org", code="OTH", is_active=True)
        c1 = models.Company(id=8201, name="Omega One", code="O1", organization_id=8101, status="Active", is_active=True)
        c2 = models.Company(id=8202, name="Omega Two", code="O2", organization_id=8101, status="Active", is_active=True)
        c3 = models.Company(id=8203, name="Foreign Mill", code="FM3", organization_id=8102, status="Active", is_active=True)
        db.add_all([org_1, org_2, c1, c2, c3])
        db.commit()

        r_admin = models.Role(
            name="SuperAdmin",
            code="SUPER_ADMIN_TEST",
            scope="system",
            status="Active",
            is_active=True,
        )
        db.add(r_admin)
        db.commit()
        permission_registry.sync_permissions(db)

        pwd = auth.get_password_hash("TestPass123!")
        user = models.User(
            id=8301,
            username="omega_admin",
            hashed_password=pwd,
            role="SuperAdmin",
            organization_id=8101,
            company_id=8201,
            is_active=True,
        )
        db.add(user)
        db.commit()
        db.add(models.UserRole(user_id=8301, role_id=r_admin.id, organization_id=8101, is_active=True))
        db.commit()
        invalidate_permissions_cache()

        token = auth.create_access_token({"sub": "omega_admin"})
        yield {
            "h1": {"Authorization": f"Bearer {token}", "X-Company-Id": "8201"},
            "h2": {"Authorization": f"Bearer {token}", "X-Company-Id": "8202"},
            "h3": {"Authorization": f"Bearer {token}", "X-Company-Id": "8203"},
        }
    finally:
        db.close()
        app.dependency_overrides.pop(get_tenant_db, None)
        app.dependency_overrides.pop(get_registry_db, None)


def test_same_company_account_to_account_transfer(env):
    # Create two bank accounts inside Company 8201
    r1 = client.post(
        "/sync/insert",
        json={
            "table": "accounts",
            "values": {
                "company_id": 8201,
                "name": "C1 Axis Bank",
                "type": "Bank",
                "opening_balance": 12000.0,
                "current_balance": 12000.0,
                "active": 1,
            },
        },
        headers=env["h1"],
    )
    assert r1.status_code == 200, r1.text
    acc1_id = r1.json()["id"]

    r2 = client.post(
        "/sync/insert",
        json={
            "table": "accounts",
            "values": {
                "company_id": 8201,
                "name": "C1 Kotak Bank",
                "type": "Bank",
                "opening_balance": 3000.0,
                "current_balance": 3000.0,
                "active": 1,
            },
        },
        headers=env["h1"],
    )
    assert r2.status_code == 200, r2.text
    acc2_id = r2.json()["id"]

    res = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 8201,
            "source_account_id": acc1_id,
            "target_account_id": acc2_id,
            "amount": 4500.0,
            "txn_date": "2026-12-10",
            "payment_mode": "NEFT",
        },
        headers=env["h1"],
    )
    assert res.status_code == 200, res.text
    data = res.json()
    assert data["is_same_company"] is True
    assert data["source_new_balance"] == 7500.0
    assert data["target_new_balance"] == 7500.0
    assert data["target_account_name"] == "C1 Kotak Bank"

    db = database.SessionLocal()
    try:
        a1 = db.query(models.Account).filter(models.Account.id == acc1_id).first()
        a2 = db.query(models.Account).filter(models.Account.id == acc2_id).first()
        assert a1.current_balance == 7500.0
        assert a2.current_balance == 7500.0
    finally:
        db.close()


def test_common_org_payment_account_visible_and_synced_across_org(env):
    # Create a Common Org Account in Company 8201
    res_ins = client.post(
        "/sync/insert",
        json={
            "table": "accounts",
            "values": {
                "company_id": 8201,
                "name": "Org Shared SBI",
                "type": "Bank",
                "opening_balance": 10000.0,
                "current_balance": 10000.0,
                "active": 1,
                "extra_data": json.dumps({
                    "account_type": "Bank",
                    "opening_balance": 10000.0,
                    "is_default": True,
                    "is_common_org": True,
                }),
            },
        },
        headers=env["h1"],
    )
    assert res_ins.status_code == 200, res_ins.text
    c1_acc_id = res_ins.json()["id"]

    # Visible in Company 8201 and Company 8202, NOT in Company 8203 (different org)
    accs_c2 = client.get("/ledger/accounts", headers=env["h2"]).json()
    c2_shared = next((a for a in accs_c2 if a["name"] == "Org Shared SBI"), None)
    assert c2_shared is not None
    assert c2_shared["current_balance"] == 10000.0
    # Company 2 preserves its own independent is_default=False
    assert json.loads(c2_shared["extra_data"])["is_default"] is False

    accs_c3 = client.get("/ledger/accounts", headers=env["h3"]).json()
    assert not any(a["name"] == "Org Shared SBI" for a in accs_c3)

    # Company 1 adds ₹5,000 Credit -> BOTH Company 1 & Company 2 become ₹15,000
    res_c1_tx = client.post(
        "/sync/insert",
        json={
            "table": "transactions",
            "values": {
                "company_id": 8201,
                "txn_date": "2026-12-10",
                "txn_type": "Credit",
                "module": "General",
                "category": "Income",
                "amount": 5000.0,
                "payment_account": "Org Shared SBI",
            },
        },
        headers=env["h1"],
    )
    assert res_c1_tx.status_code == 200, res_c1_tx.text

    c1_after_add = next(a for a in client.get("/ledger/accounts", headers=env["h1"]).json() if a["name"] == "Org Shared SBI")
    c2_after_add = next(a for a in client.get("/ledger/accounts", headers=env["h2"]).json() if a["name"] == "Org Shared SBI")
    assert c1_after_add["current_balance"] == 15000.0
    assert c2_after_add["current_balance"] == 15000.0

    # Company 2 deducts ₹2,200 Debit -> BOTH Company 1 & Company 2 become ₹12,800
    res_c2_tx = client.post(
        "/sync/insert",
        json={
            "table": "transactions",
            "values": {
                "company_id": 8202,
                "txn_date": "2026-12-10",
                "txn_type": "Debit",
                "module": "General",
                "category": "Expense",
                "amount": 2200.0,
                "payment_account": "Org Shared SBI",
            },
        },
        headers=env["h2"],
    )
    assert res_c2_tx.status_code == 200, res_c2_tx.text

    c1_after_ded = next(a for a in client.get("/ledger/accounts", headers=env["h1"]).json() if a["name"] == "Org Shared SBI")
    c2_after_ded = next(a for a in client.get("/ledger/accounts", headers=env["h2"]).json() if a["name"] == "Org Shared SBI")
    assert c1_after_ded["current_balance"] == 12800.0
    assert c2_after_ded["current_balance"] == 12800.0

    # Transferring from Common Org Account in Company 1 to the SAME Common Org Account in Company 2 is blocked
    res_dup = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 8202,
            "source_account_id": c1_acc_id,
            "target_account_id": c2_shared["id"],
            "amount": 1000.0,
        },
        headers=env["h1"],
    )
    assert res_dup.status_code == 400


def test_employee_comprehensive_report_endpoint(env):
    db = database.SessionLocal()
    try:
        emp = models.Employee(
            company_id=8201,
            name="Karthik",
            designation="Operator",
            phone="9876543210",
            wage_type="Daily",
            wage_rate=800.0,
            daily_working_hours=8.0,
            permission_rate=100.0,
        )
        db.add(emp)
        db.commit()
        db.refresh(emp)

        db.add_all([
            models.Attendance(
                company_id=8201,
                employee_id=emp.id,
                date=datetime(2026, 12, 1),
                status="Present",
                hours_worked=8.0,
                permission_hours=1.0,
                calculated_daily_salary=700.0,
                holiday_additional_pay=0.0,
            ),
            models.Attendance(
                company_id=8201,
                employee_id=emp.id,
                date=datetime(2026, 11, 20),
                status="Half Day",
                hours_worked=4.0,
                permission_hours=0.0,
                calculated_daily_salary=400.0,
                holiday_additional_pay=0.0,
            ),
            models.WageRecord(
                company_id=8201,
                employee_id=emp.id,
                date=datetime(2026, 12, 2),
                description="Advance",
                amount=1500.0,
                is_paid=False,
                payroll_id=0,
            ),
            models.WageRecord(
                company_id=8201,
                employee_id=emp.id,
                date=datetime(2026, 12, 5),
                description="Advance Deduction",
                amount=500.0,
                is_paid=True,
                payroll_id=101,
            ),
            models.WageRecord(
                company_id=8201,
                employee_id=emp.id,
                date=datetime(2026, 12, 3),
                description="Job Work: Husk Sorting (50 Units)",
                amount=600.0,
                is_paid=True,
                payroll_id=101,
            ),
            models.JobWorkEntrie(
                company_id=8201,
                job_type="Husk Sorting",
                price_per_unit=24.0,
                quantity=50.0,
                total_amount=1200.0,
                date="2026-12-03",
                employee_ids=f"{emp.id},999",
                employee_names="Karthik, Other",
                share_per_employee=600.0,
            ),
            models.Payroll(
                id=101,
                company_id=8201,
                employee_id=emp.id,
                from_date="2026-12-01",
                to_date="2026-12-05",
                create_date="2026-12-05",
                wage_type="Daily",
                wage_rate=800.0,
                attendance_salary=700.0,
                jobwork_salary=600.0,
                gross_salary=1300.0,
                advance_deduction=500.0,
                permission_hours=1.0,
                permission_deduction=100.0,
                net_salary=700.0,
                paid_amount=700.0,
                balance=0.0,
                status="Paid",
                payment_account="C1 Kotak Bank",
            ),
        ])
        db.commit()
        emp_id = emp.id
    finally:
        db.close()

    res_all = client.get(f"/hr/employees/{emp_id}/report", headers=env["h1"])
    assert res_all.status_code == 200, res_all.text
    rep = res_all.json()
    assert rep["employee"]["name"] == "Karthik"
    assert rep["summary"]["attendance_records"] == 2
    assert rep["summary"]["present_days"] == 1
    assert rep["summary"]["half_days"] == 1
    assert rep["summary"]["total_attendance_salary"] == 1100.0
    assert rep["summary"]["job_work_count"] == 1
    assert rep["summary"]["job_work_total"] == 600.0
    assert rep["summary"]["current_advance_balance"] == 1000.0
    assert rep["summary"]["payroll_count"] == 1
    assert rep["summary"]["payroll_paid_amount"] == 700.0
    assert len(rep["advances"]) == 2
    assert len(rep["salary_wages"]) == 1

    # Date filter excludes November Half Day while keeping all-time current_advance_balance
    res_dec = client.get(
        f"/hr/employees/{emp_id}/report?from_date=2026-12-01&to_date=2026-12-10",
        headers=env["h1"],
    )
    assert res_dec.status_code == 200
    dec_rep = res_dec.json()
    assert dec_rep["summary"]["attendance_records"] == 1
    assert dec_rep["summary"]["half_days"] == 0
    assert dec_rep["summary"]["current_advance_balance"] == 1000.0
