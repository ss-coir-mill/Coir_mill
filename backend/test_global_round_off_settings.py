import json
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
from services.rounding_service import (
    apply_round_off,
    get_company_round_off_rules,
    get_company_round_off_settings,
    is_round_off_editable,
    normalize_round_off_rule,
)
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_global_round_off.db"
_ro_engine = create_engine(
    f"sqlite:///{SCRATCH_DB.as_posix()}",
    connect_args={"check_same_thread": False},
)
_RoSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_ro_engine)

client = TestClient(app)


def _get_ro_db():
    db = _RoSessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture(scope="module")
def ro_env():
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)
    prev_db = app.dependency_overrides.get(database.get_db)
    app.dependency_overrides[get_tenant_db] = _get_ro_db
    app.dependency_overrides[get_registry_db] = _get_ro_db
    app.dependency_overrides[database.get_db] = _get_ro_db

    if SCRATCH_DB.exists():
        _ro_engine.dispose()
        SCRATCH_DB.unlink()

    models.Base.metadata.create_all(bind=_ro_engine)
    db = _RoSessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9701, org_name="RO Org", code="ROO", is_active=True)
        db.add(org)
        db.commit()

        comp = models.Company(id=9801, name="RO Coir Mill", organization_id=9701, status="Active", is_active=True)
        db.add(comp)
        db.commit()

        sys_user = models.User(
            id=9901,
            username="ro_superadmin",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="SuperAdmin",
            is_global_admin=True,
            is_active=True,
        )
        pref_only_user = models.User(
            id=9902,
            username="ro_pref_only_admin",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="Manager",
            organization_id=9701,
            company_id=9801,
            is_global_admin=False,
            is_active=True,
        )
        basic_hr = models.User(
            id=9903,
            username="ro_hr_clerk",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="User",
            organization_id=9701,
            company_id=9801,
            is_global_admin=False,
            is_active=True,
        )
        db.add_all([sys_user, pref_only_user, basic_hr])
        db.flush()

        sys_role = models.Role(
            name="RO System Admin",
            code="RO_SYS_ADMIN",
            scope="system",
            is_active=True,
            status="Active",
        )
        hr_role = models.Role(
            name="RO HR Clerk",
            code="RO_HR_CLERK",
            scope="company",
            organization_id=9701,
            is_active=True,
            status="Active",
        )
        pref_only_role = models.Role(
            name="Pref Only Manager",
            code="RO_PREF_ONLY",
            scope="company",
            organization_id=9701,
            is_active=True,
            status="Active",
        )
        db.add_all([sys_role, hr_role, pref_only_role])
        db.flush()
        db.add(models.UserRole(user_id=9901, role_id=sys_role.id, is_active=True))
        for code in ("hr.employees.view", "hr.employees.create", "hr.employees.edit", "hr.payroll.view", "hr.payroll.calculate", "hr.payroll.disburse"):
            p = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
            if p:
                db.add(models.RolePermission(role_id=hr_role.id, permission_id=p.id))
        for code in ("settings.preferences.view", "settings.preferences.manage"):
            p = db.query(models.Permission).filter(models.Permission.permission_code == code).first()
            if p:
                db.add(models.RolePermission(role_id=pref_only_role.id, permission_id=p.id))

        db.add(models.UserRole(user_id=9902, role_id=pref_only_role.id, company_id=9801, is_active=True))
        db.add(models.UserRole(user_id=9903, role_id=hr_role.id, company_id=9801, is_active=True))
        db.commit()
    finally:
        db.close()

    sys_headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_superadmin', 'user_id': 9901, 'role': 'SuperAdmin'})}", "X-Company-ID": "9801"}
    pref_headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_pref_only_admin', 'user_id': 9902, 'role': 'Manager'})}", "X-Company-ID": "9801"}
    clerk_headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_hr_clerk', 'user_id': 9903, 'role': 'User'})}", "X-Company-ID": "9801"}

    yield {"sys": sys_headers, "pref_only": pref_headers, "clerk": clerk_headers}

    app.dependency_overrides.clear()
    if prev_tenant is not None:
        app.dependency_overrides[get_tenant_db] = prev_tenant
    if prev_reg is not None:
        app.dependency_overrides[get_registry_db] = prev_reg
    if prev_db is not None:
        app.dependency_overrides[database.get_db] = prev_db
    _ro_engine.dispose()
    if SCRATCH_DB.exists():
        SCRATCH_DB.unlink()


def test_apply_round_off_three_part_matrix():
    # Modes without rounding
    assert apply_round_off(123.74, {"mode": "none", "precision": "10", "method": "up"}) == 123.74
    assert apply_round_off(123.74, {"mode": "editable", "precision": "10", "method": "up"}) == 123.74
    assert not is_round_off_editable({"mode": "none", "precision": "1", "method": "normal"})
    assert not is_round_off_editable({"mode": "round_off", "precision": "1", "method": "normal"})
    assert is_round_off_editable({"mode": "editable", "precision": "10", "method": "up"})
    assert is_round_off_editable({"mode": "round_off_editable", "precision": "10", "method": "up"})

    # Precision 1s
    assert apply_round_off(12.49, {"mode": "round_off", "precision": "1", "method": "normal"}) == 12.0
    assert apply_round_off(12.50, {"mode": "round_off", "precision": "1", "method": "normal"}) == 13.0
    assert apply_round_off(12.01, {"mode": "round_off", "precision": "1", "method": "up"}) == 13.0
    assert apply_round_off(12.99, {"mode": "round_off", "precision": "1", "method": "down"}) == 12.0
    assert apply_round_off(-12.01, {"mode": "round_off", "precision": "1", "method": "down"}) == -13.0

    # Precision 5s
    assert apply_round_off(12.49, {"mode": "round_off", "precision": "5", "method": "normal"}) == 10.0
    assert apply_round_off(12.50, {"mode": "round_off", "precision": "5", "method": "normal"}) == 15.0
    assert apply_round_off(10.01, {"mode": "round_off", "precision": "5", "method": "up"}) == 15.0
    assert apply_round_off(14.99, {"mode": "round_off", "precision": "5", "method": "down"}) == 10.0

    # Precision 10s
    assert apply_round_off(14.99, {"mode": "round_off", "precision": "10", "method": "normal"}) == 10.0
    assert apply_round_off(15.00, {"mode": "round_off", "precision": "10", "method": "normal"}) == 20.0
    assert apply_round_off(12341.0, {"mode": "round_off_editable", "precision": "10", "method": "up"}) == 12350.0
    assert apply_round_off(12349.0, {"mode": "round_off", "precision": "10", "method": "down"}) == 12340.0

    # Precision Both 5s & 10s: single-pass without sequential double rounding!
    # 12.50 stays 15.0 (NOT double-rounded 12.50 -> 15 -> 20)
    assert apply_round_off(12.49, {"mode": "round_off", "precision": "5_10", "method": "normal"}) == 10.0
    assert apply_round_off(12.50, {"mode": "round_off", "precision": "5_10", "method": "normal"}) == 15.0
    assert apply_round_off(17.49, {"mode": "round_off", "precision": "5_10", "method": "normal"}) == 15.0
    assert apply_round_off(17.50, {"mode": "round_off", "precision": "5_10", "method": "normal"}) == 20.0
    assert apply_round_off(12.01, {"mode": "round_off_editable", "precision": "5_10", "method": "up"}) == 15.0
    assert apply_round_off(14.99, {"mode": "round_off", "precision": "5_10", "method": "down"}) == 10.0


def test_global_round_off_config_hr_payroll_audit_and_historical_preservation(ro_env):
    sys_h = ro_env["sys"]
    clerk_h = ro_env["clerk"]

    # 1. Configure 3-part Global Round-Off Settings via SuperAdmin:
    #    - Conversion Rate: round_off_editable, precision=5, method=up (995 / 8 = 124.375 -> 125.0)
    #    - Permission Deduction: round_off, precision=10, method=up (125 -> 130.0)
    #    - Final Net Salary: round_off_editable, precision=5_10, method=up (995 - 130 = 865 -> 865.0)
    res_g = client.put(
        "/global-format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_rules": {
                    "round_off_conversion_rate": {"mode": "round_off_editable", "precision": "5", "method": "up"},
                    "round_off_permission_deduction": {"mode": "round_off", "precision": "10", "method": "up"},
                    "round_off_final_net_salary": {"mode": "round_off_editable", "precision": "10", "method": "up"},
                    "round_off_purchase_total": {"mode": "round_off", "precision": "5_10", "method": "normal"},
                    "round_off_sales_total": {"mode": "round_off", "precision": "1", "method": "up"},
                },
            },
        },
        headers=sys_h,
    )
    assert res_g.status_code == 200, res_g.text
    rules = res_g.json()["preferences"]["round_off_rules"]
    assert rules["round_off_conversion_rate"] == {"mode": "round_off_editable", "precision": "5", "method": "up"}
    assert rules["round_off_permission_deduction"] == {"mode": "round_off", "precision": "10", "method": "up"}
    assert rules["round_off_final_net_salary"] == {"mode": "round_off_editable", "precision": "10", "method": "up"}
    assert rules["round_off_purchase_total"] == {"mode": "round_off", "precision": "5_10", "method": "normal"}
    assert rules["round_off_sales_total"] == {"mode": "round_off", "precision": "1", "method": "up"}

    db = _RoSessionLocal()
    try:
        resolved = get_company_round_off_rules(db, 9801)
        assert resolved["round_off_conversion_rate"]["mode"] == "round_off_editable"
        assert resolved["round_off_purchase_total"] == {"mode": "round_off", "precision": "5_10", "method": "normal"}
        assert get_company_round_off_settings(db, 9801)["round_off_sales_total"]["method"] == "up"
    finally:
        db.close()

    # 2. HR Conversion Rate Preview uses (round_off_editable, 5, up): 995 / 8 = 124.375 -> 125.0
    conv_res = client.get(
        "/hr/conversion-rate/preview?wage_type=Daily&wage_rate=995&daily_working_hours=8",
        headers=clerk_h,
    )
    assert conv_res.status_code == 200, conv_res.text
    assert conv_res.json()["conversion_rate"] == 125.0

    # 3. Calculate Payroll:
    #    1 hr perm * 125 = 125 -> perm_ded (10, up) = 130.0
    #    995 - 130 = 865.0 -> final_net (round_off_editable, 10, up) = 870.0
    emp_res = client.post(
        "/hr/employees",
        json={"name": "Round Off Worker", "wage_type": "Daily", "wage_rate": 995.0, "daily_working_hours": 8.0},
        headers=sys_h,
    )
    assert emp_res.status_code in (200, 201), emp_res.text
    emp_id = emp_res.json()["id"]
    assert emp_res.json()["calculated_permission_rate"] == 125.0

    db = _RoSessionLocal()
    try:
        db.add(
            models.Attendance(
                company_id=9801,
                employee_id=emp_id,
                date=datetime(2026, 12, 10),
                status="Present",
                hours_worked=8.0,
                permission_hours=1.0,
                permission_reason="Clinic",
            )
        )
        db.commit()
    finally:
        db.close()

    calc_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-12-10", "to_date": "2026-12-10", "employee_ids": [emp_id]},
        headers=sys_h,
    )
    assert calc_res.status_code in (200, 201), calc_res.text
    pr = calc_res.json()[0]
    assert pr["permission_deduction"] == 130.0
    assert pr["net_salary"] == 870.0

    # Manual override on Final Net Salary in round_off_editable preserves original calculated amount for audit
    pay_res = client.post(
        f"/hr/payroll/{pr['id']}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 0.0, "net_salary": 850.0, "remarks": "Manual negotiation"},
        headers=clerk_h,
    )
    assert pay_res.status_code == 200, pay_res.text
    updated_bd = json.loads(pay_res.json()["calculation_breakdown"])
    assert updated_bd["original_calculated_net_salary"] == 870.0
    assert updated_bd["raw_net_salary"] == 865.0
    assert updated_bd["final_net_salary"] == 850.0
    assert updated_bd["manual_net_salary_override"] is True

    # 4. Changing Global Round-Off Settings later MUST NOT corrupt historical payroll, and round_off_editable still allows manual conversion rate!
    res_g2 = client.put(
        "/global-format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_rules": {
                    "round_off_conversion_rate": {"mode": "round_off_editable", "precision": "5", "method": "down"},
                    "round_off_permission_deduction": {"mode": "round_off", "precision": "1", "method": "down"},
                    "round_off_final_net_salary": {"mode": "round_off", "precision": "1", "method": "down"},
                },
            },
        },
        headers=sys_h,
    )
    assert res_g2.status_code == 200, res_g2.text

    hist_res = client.get("/hr/payroll", headers=sys_h)
    assert hist_res.status_code == 200
    saved_row = next(r for r in hist_res.json() if r["id"] == pr["id"])
    assert saved_row["net_salary"] == 850.0
    assert saved_row["permission_deduction"] == 130.0

    # Round Off + Editable conversion rate allows clerk manual override while storing auto rate
    emp2_res = client.post(
        "/hr/employees",
        json={
            "name": "Editable Rate Worker",
            "wage_type": "Daily",
            "wage_rate": 800.0,
            "daily_working_hours": 8.0,
            "permission_rate_mode": "manual",
            "permission_rate": 111.5,
        },
        headers=clerk_h,
    )
    assert emp2_res.status_code in (200, 201), emp2_res.text
    assert emp2_res.json()["permission_rate"] == 111.5


def test_round_off_rbac_and_permission_isolation(ro_env):
    pref_h = ro_env["pref_only"]
    clerk_h = ro_env["clerk"]
    sys_h = ro_env["sys"]

    # Unauthorized user (HR Clerk) was NOT auto-granted settings.round_off.manage or settings.preferences.manage
    res_clerk = client.get("/auth/me", headers=clerk_h)
    if res_clerk.status_code == 200:
        me = res_clerk.json()
        perms = set(me.get("permissions") or [])
        assert "settings.round_off.manage" not in perms
        assert "settings.global_preferences.manage" not in perms

    # Clear global enforcement temporarily to verify org-level round_off.manage gate for pref_only user
    res_clear = client.put(
        "/global-format-settings",
        json={"reset_to_default": True},
        headers=sys_h,
    )
    assert res_clear.status_code == 200

    # Even if user has settings.preferences.manage, they should be denied changing round_off_rules without settings.round_off.manage when global is not enforced
    db = _RoSessionLocal()
    try:
        # Mark global_enforced False on app_configurations so org check executes
        g_rows = db.query(models.AppConfiguration).filter(
            models.AppConfiguration.category == "__GLOBAL_FORMAT_SETTINGS__"
        ).all()
        for r in g_rows:
            r.status = "Inactive"
        db.commit()
    finally:
        db.close()

    res_org_deny = client.put(
        "/organisations/9701/format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_rules": {
                    "round_off_sales_total": {"mode": "round_off", "precision": "10", "method": "up"},
                },
            },
        },
        headers=pref_h,
    )
    assert res_org_deny.status_code == 403, res_org_deny.text

    # Job Work Types & Round-Off Settings permissions exist cleanly in registry
    db = _RoSessionLocal()
    try:
        codes = {p.permission_code for p in db.query(models.Permission).all()}
        for expected in (
            "settings.round_off.view",
            "settings.round_off.manage",
            "lookup.job_type.view",
            "lookup.job_type.create",
            "lookup.job_type.edit",
            "lookup.job_type.status",
            "lookup.job_type.delete",
            "ledger.periods.view",
            "ledger.periods.manage",
            "ledger.periods.close",
            "ledger.periods.reopen",
        ):
            assert expected in codes, f"Missing permission: {expected}"
    finally:
        db.close()


def test_live_conversion_rate_payroll_settlement_and_invoice_round_off(ro_env):
    sys_h = ro_env["sys"]

    # 1. Configure live Global Round-Off Settings across all 5 sections
    cfg_res = client.put(
        "/global-format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_rules": {
                    "round_off_conversion_rate": {"mode": "round_off", "precision": "10", "method": "up"},
                    "round_off_permission_deduction": {"mode": "round_off", "precision": "5", "method": "down"},
                    "round_off_final_net_salary": {"mode": "round_off", "precision": "10", "method": "up"},
                    "round_off_purchase_total": {"mode": "round_off", "precision": "5", "method": "normal"},
                    "round_off_sales_total": {"mode": "round_off", "precision": "10", "method": "up"},
                },
            },
        },
        headers=sys_h,
    )
    assert cfg_res.status_code == 200, cfg_res.text

    # 2. Verify GET /hr/employees & GET /hr/employees/{id} compute LIVE conversion rate for existing auto employees
    emp_auto_res = client.post(
        "/hr/employees",
        json={"name": "Live Auto Emp", "wage_type": "Daily", "wage_rate": 1000.0, "daily_working_hours": 8.0},
        headers=sys_h,
    )
    assert emp_auto_res.status_code in (200, 201), emp_auto_res.text
    emp_auto = emp_auto_res.json()
    assert emp_auto["permission_rate"] == 130.0  # 1000/8=125 -> ceil 10 = 130

    # Change conversion rate rule to Floor 10 (125 -> 120) WITHOUT re-saving employee
    cfg_res2 = client.put(
        "/global-format-settings",
        json={
            "date_format": "dd/MM/yyyy",
            "currency_symbol": "₹",
            "currency_code": "INR",
            "preferences": {
                "round_off_rules": {
                    "round_off_conversion_rate": {"mode": "round_off", "precision": "10", "method": "down"},
                    "round_off_permission_deduction": {"mode": "round_off", "precision": "5", "method": "down"},
                    "round_off_final_net_salary": {"mode": "round_off", "precision": "10", "method": "up"},
                    "round_off_purchase_total": {"mode": "round_off", "precision": "5", "method": "normal"},
                    "round_off_sales_total": {"mode": "round_off", "precision": "10", "method": "up"},
                },
            },
        },
        headers=sys_h,
    )
    assert cfg_res2.status_code == 200, cfg_res2.text

    list_emps = client.get("/hr/employees", headers=sys_h).json()
    matched_list = [e for e in list_emps if e["id"] == emp_auto["id"]][0]
    assert matched_list["permission_rate"] == 120.0
    assert matched_list["calculated_permission_rate"] == 120.0
    single_emp = client.get(f"/hr/employees/{emp_auto['id']}", headers=sys_h).json()
    assert single_emp["permission_rate"] == 120.0

    # 3. Payroll settlement updates attendance_salary/gross_salary when permission_deduction changes (is_final_att_sal=True)
    att_res = client.post(
        "/hr/attendance",
        json={
            "employee_id": emp_auto["id"],
            "date": "2026-08-12",
            "status": "Present",
            "hours_worked": 8.0,
            "permission_hours": 1.0,
            "permission_reason": "Personal",
        },
        headers=sys_h,
    )
    assert att_res.status_code in (200, 201), att_res.text

    calc_res = client.post(
        "/hr/payroll/calculate",
        json={"from_date": "2026-08-12", "to_date": "2026-08-12", "employee_ids": [emp_auto["id"]], "allow_duplicate_period": True},
        headers=sys_h,
    )
    assert calc_res.status_code in (200, 201), calc_res.text
    payroll = calc_res.json()[0]
    # Base=1000, live rate=120 -> perm=120, gross=880 -> ceil10=880
    assert payroll["permission_deduction"] == 120.0
    assert payroll["net_salary"] == 880.0

    # Update permission_deduction during payment to 105 without manual net_salary override:
    # Base=1000 - 105 = 895 -> ceil 10 = 900.0
    pay_res = client.post(
        f"/hr/payroll/{payroll['id']}/payment",
        json={"advance_deduction": 0.0, "paid_amount": 0.0, "payment_date": "2026-08-12", "permission_deduction": 105.0},
        headers=sys_h,
    )
    assert pay_res.status_code == 200, pay_res.text
    db = _RoSessionLocal()
    try:
        updated_p = db.query(models.Payroll).filter(models.Payroll.id == payroll["id"]).first()
        assert updated_p.permission_deduction == 105.0
        assert updated_p.gross_salary == 895.0
        assert updated_p.net_salary == 900.0
        bd = json.loads(updated_p.calculation_breakdown)
        assert bd["manual_net_salary_override"] is False
        assert bd["manual_permission_deduction_override"] is True
    finally:
        db.close()

    # 4. Purchase Invoice & GST Invoice Round-Off calculation & historical preservation
    db = _RoSessionLocal()
    try:
        vend = models.Vendor(company_id=9801, name="RO Vendor", phone="99999")
        cust = models.GstCustomer(company_id=9801, name_board="RO Client")
        db.add_all([vend, cust])
        db.flush()
        vend_id = vend.id
        gi = models.GstInvoice(
            company_id=9801,
            invoice_no="RO-GINV-1",
            date="12/08/2026",
            customer_id=cust.id,
            taxable_amount=1002.40,
            cgst_amount=0.0,
            sgst_amount=0.0,
            igst_amount=0.0,
            grand_total=1002.40,
            status="Unpaid",
        )
        db.add(gi)
        db.commit()
        gi_id = gi.id
    finally:
        db.close()

    pinv_res = client.post(
        "/inventory/purchase-invoices",
        json={
            "invoice_no": "RO-PINV-1",
            "invoice_date": "12/08/2026",
            "vendor_id": vend_id,
            "taxable_amount": 1002.40,
            "apply_round_off": True,
            "items": [{"description": "Fiber", "qty": 1, "rate": 1002.40, "amount": 1002.40, "taxable_amount": 1002.40, "item_total": 1002.40}],
        },
        headers=sys_h,
    )
    assert pinv_res.status_code in (200, 201), pinv_res.text
    pinv_data = pinv_res.json()
    assert pinv_data["grand_total"] == 1000.0  # nearest 5 normal: 1002.40 -> 1000.0
    assert pinv_data["round_off"] == -2.4

    ginv_upd = client.put(
        f"/sales/gst-invoices/{gi_id}",
        json={"taxable_amount": 1002.40, "apply_round_off": True},
        headers=sys_h,
    )
    assert ginv_upd.status_code == 200, ginv_upd.text
    assert ginv_upd.json()["grand_total"] == 1010.0  # ceil 10: 1002.40 -> 1010.0
    assert ginv_upd.json()["round_off"] == 7.6
