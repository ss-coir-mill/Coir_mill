import json
import os
import sys

os.environ["TESTING"] = "1"
os.environ["ALLOW_SQLITE"] = "1"
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__))))

import pytest
from pathlib import Path
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from services.financial_period_service import ensure_financial_period_tables
from services.invoice_payment_service import ensure_payment_management_schema
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_party_mgmt_gen_txn.db"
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


@pytest.fixture
def pm_env():
    prev_db = app.dependency_overrides.get(database.get_db)
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)

    app.dependency_overrides[database.get_db] = _get_db
    app.dependency_overrides[get_tenant_db] = _get_db
    app.dependency_overrides[get_registry_db] = _get_db

    if SCRATCH_DB.exists():
        _engine.dispose()
        SCRATCH_DB.unlink()

    models.Base.metadata.create_all(bind=_engine)
    db = _SessionLocal()
    ensure_financial_period_tables(db)
    ensure_payment_management_schema(db)
    permission_registry.sync_permissions(db)
    invalidate_permissions_cache()

    org = models.Organization(organization_id=880, org_name="Party Org", code="PRTY", is_active=True)
    db.add(org)
    db.commit()

    c1 = models.Company(
        id=8811,
        organization_id=880,
        name="Coir Alpha",
        code="COA",
        status="Active",
        is_active=True,
    )
    c2 = models.Company(
        id=8812,
        organization_id=880,
        name="Coir Beta",
        code="COB",
        status="Active",
        is_active=True,
    )
    db.add_all([c1, c2])
    db.commit()

    admin_user = models.User(
        id=8801,
        username="pm_super",
        email="pm_super@test.com",
        hashed_password=auth.get_password_hash("Pass123!"),
        role="SuperAdmin",
        is_global_admin=True,
        organization_id=880,
        company_id=8811,
        is_active=True,
        status="Active",
    )
    ro_user = models.User(
        id=8802,
        username="pm_viewer",
        email="pm_viewer@test.com",
        hashed_password=auth.get_password_hash("Pass123!"),
        role="ReadOnly",
        is_global_admin=False,
        organization_id=880,
        company_id=8811,
        is_active=True,
        status="Active",
    )
    db.add_all([admin_user, ro_user])
    db.commit()

    cash = models.Account(company_id=8811, name="Petty Cash", type="Cash", opening_balance=20000.0, current_balance=20000.0, active=1)
    bank1 = models.Account(company_id=8811, name="SBI Bank", type="Bank", opening_balance=50000.0, current_balance=50000.0, active=1)
    bank2 = models.Account(company_id=8811, name="HDFC Bank", type="Bank", opening_balance=30000.0, current_balance=30000.0, active=1)
    emp = models.Employee(company_id=8811, name="Senthil", wage_type="Daily", wage_rate=500.0, is_active=True)
    vend = models.Vendor(company_id=8811, name="Fiber Supplier A", phone="9999990001")
    cli = models.Client(company_id=8811, company_name="Export Buyer B", contact_person="K", phone="9999990002", address="TN")
    db.add_all([cash, bank1, bank2, emp, vend, cli])
    db.commit()

    def make_headers(user, comp_id):
        tok = auth.create_access_token(data={"sub": user.username, "role": user.role, "company_id": comp_id})
        return {"Authorization": f"Bearer {tok}", "X-Company-Id": str(comp_id)}

    yield {
        "db": db,
        "headers": make_headers(admin_user, 8811),
        "headers_c2": make_headers(admin_user, 8812),
        "headers_ro": make_headers(ro_user, 8811),
        "cash_id": cash.id,
        "bank1_id": bank1.id,
        "bank2_id": bank2.id,
        "emp_id": emp.id,
        "vendor_id": vend.id,
        "client_id": cli.id,
    }

    db.close()
    _engine.dispose()
    if SCRATCH_DB.exists():
        SCRATCH_DB.unlink()
    app.dependency_overrides.clear()
    if prev_db:
        app.dependency_overrides[database.get_db] = prev_db
    if prev_tenant:
        app.dependency_overrides[get_tenant_db] = prev_tenant
    if prev_reg:
        app.dependency_overrides[get_registry_db] = prev_reg


def _acc_bal(db, acc_id: int) -> float:
    db.expire_all()
    row = db.query(models.Account).filter(models.Account.id == acc_id).first()
    return float(row.current_balance or 0.0)


def test_other_party_crud_rbac_and_period_carry_forward(pm_env):
    h1 = pm_env["headers"]
    h2 = pm_env["headers_c2"]
    h_ro = pm_env["headers_ro"]

    # Read-only cannot create Other Party
    ro_res = client.post("/parties/other", headers=h_ro, json={"name": "Blocked Party"})
    assert ro_res.status_code == 403

    # Create Other Party in company 8811
    c_res = client.post(
        "/parties/other",
        headers=h1,
        json={
            "name": "Transport Contractor X",
            "phone": "9876543210",
            "address": "Pollachi",
            "bank_accounts": json.dumps([{"bank_name": "IOB", "ac_no": "12345", "ifsc": "IOBA0001"}]),
            "upi_ids": json.dumps([{"label": "Primary", "upi_id": "x@upi"}]),
        },
    )
    assert c_res.status_code == 200, c_res.text
    op_id = c_res.json()["id"]

    # Tenant isolation: Company 8812 cannot see or edit Company 8811's Other Party
    c2_list = client.get("/parties/other", headers=h2)
    assert c2_list.status_code == 200
    assert all(p["id"] != op_id for p in c2_list.json())

    # Create FY Period 1 and set Opening Balance on Other Party
    p1_res = client.post(
        "/financial-periods",
        headers=h1,
        json={"name": "FY 2026-27", "start_date": "2026-04-01", "end_date": "2027-03-31", "auto_carry_forward": True},
    )
    assert p1_res.status_code == 200, p1_res.text
    p1_id = p1_res.json()["id"]

    ob_res = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        headers=h1,
        json={
            "entity_type": "other_party",
            "entity_id": op_id,
            "opening_balance": 4000.0,
            "balance_direction": "debit",
        },
    )
    assert ob_res.status_code == 200, ob_res.text

    # Outgo ₹3,000 + Income ₹1,000 -> Closing = 4000 + 3000 - 1000 = 6000 Dr
    out_res = client.post(
        "/ledger/multi-transactions",
        headers=h1,
        json={
            "txn_date": "2026-10-10",
            "txn_type": "Debit",
            "module": "General",
            "category": "Transport Advance",
            "description": "Advance to Transport X",
            "party_type": "other_party",
            "party_id": op_id,
            "payment_splits": [
                {"payment_account_id": pm_env["cash_id"], "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": pm_env["bank1_id"], "amount": 2000.0, "payment_mode": "NEFT"},
            ],
        },
    )
    assert out_res.status_code == 200, out_res.text

    inc_res = client.post(
        "/ledger/multi-transactions",
        headers=h1,
        json={
            "txn_date": "2026-10-12",
            "txn_type": "Credit",
            "module": "General",
            "category": "Transport Refund",
            "description": "Refund from Transport X",
            "party_type": "other_party",
            "party_id": op_id,
            "payment_splits": [
                {"payment_account_id": pm_env["cash_id"], "amount": 1000.0, "payment_mode": "Cash"},
            ],
        },
    )
    assert inc_res.status_code == 200, inc_res.text

    eb = client.get(f"/financial-periods/entity-balances?entity_type=other_party&period_id={p1_id}", headers=h1)
    assert eb.status_code == 200, eb.text
    row = next(r for r in eb.json()["items"] if r["entity_id"] == op_id)
    assert row["opening_balance"] == pytest.approx(4000.0)
    assert row["total_increases"] == pytest.approx(3000.0)
    assert row["total_decreases"] == pytest.approx(1000.0)
    assert row["closing_balance"] == pytest.approx(6000.0)
    assert row["closing_direction"] == "debit"

    # Close Period 1 -> Period 2 automatically receives ₹6,000 Dr carry-forward
    close_res = client.post(
        f"/financial-periods/{p1_id}/close",
        headers=h1,
        json={"create_next_period": True, "next_period_name": "FY 2027-28"},
    )
    assert close_res.status_code == 200, close_res.text
    p2_id = close_res.json()["next_period"]["id"]
    eb2 = client.get(f"/financial-periods/entity-balances?entity_type=other_party&period_id={p2_id}", headers=h1)
    row2 = next(r for r in eb2.json()["items"] if r["entity_id"] == op_id)
    assert row2["opening_balance"] == pytest.approx(6000.0)
    assert row2["opening_direction"] == "debit"


def test_general_transaction_party_linking_all_types_split_edit_delete_no_double_count(pm_env):
    db = pm_env["db"]
    h = pm_env["headers"]
    cash_id = pm_env["cash_id"]
    bank1_id = pm_env["bank1_id"]
    bank2_id = pm_env["bank2_id"]

    p_res = client.post(
        "/financial-periods",
        headers=h,
        json={"name": "FY 2026-27", "start_date": "2026-04-01", "end_date": "2027-03-31"},
    )
    assert p_res.status_code == 200
    pid = p_res.json()["id"]

    # Set opening balances: Vendor Cr 20,000; Client Dr 15,000; Employee Dr 2,000
    for etype, eid, amt, d in [
        ("vendor", pm_env["vendor_id"], 20000.0, "credit"),
        ("client", pm_env["client_id"], 15000.0, "debit"),
        ("employee_advance", pm_env["emp_id"], 2000.0, "debit"),
    ]:
        r = client.post(
            f"/financial-periods/{pid}/opening-balances",
            headers=h,
            json={"entity_type": etype, "entity_id": eid, "opening_balance": amt, "balance_direction": d},
        )
        assert r.status_code == 200, r.text

    # Create Other Party
    op_res = client.post("/parties/other", headers=h, json={"name": "Other Party Y"})
    assert op_res.status_code == 200
    op_id = op_res.json()["id"]

    # 1. Multi-split Outgo (Cash 1000 + SBI 2000 + HDFC 5000 = 8000) to Vendor -> reduces payable 20000 -> 12000
    v_res = client.post(
        "/ledger/multi-transactions",
        headers=h,
        json={
            "txn_date": "2026-10-15",
            "txn_type": "Debit",
            "module": "General",
            "category": "Vendor Settlement",
            "description": "Direct non-invoice payment",
            "party_type": "vendor",
            "party_id": pm_env["vendor_id"],
            "payment_splits": [
                {"payment_account_id": cash_id, "amount": 1000.0, "payment_mode": "Cash"},
                {"payment_account_id": bank1_id, "amount": 2000.0, "payment_mode": "NEFT"},
                {"payment_account_id": bank2_id, "amount": 5000.0, "payment_mode": "RTGS"},
            ],
        },
    )
    assert v_res.status_code == 200, v_res.text
    v_src_id = v_res.json()["source_record_id"]

    # Ensure zero Purchase Invoices or RM Purchases were created!
    assert db.query(models.PurchaseInvoice).count() == 0
    assert db.query(models.RawMaterialPurchase).count() == 0

    assert _acc_bal(db, cash_id) == pytest.approx(19000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(48000.0)
    assert _acc_bal(db, bank2_id) == pytest.approx(25000.0)

    v_bal = client.get(f"/financial-periods/entity-balances?entity_type=vendor&period_id={pid}", headers=h).json()["items"][0]
    assert v_bal["total_decreases"] == pytest.approx(8000.0)
    assert v_bal["closing_balance"] == pytest.approx(12000.0)

    # 2. Income (4000) from Client -> reduces receivable 15000 -> 11000, zero Invoices created
    c_res = client.post(
        "/ledger/multi-transactions",
        headers=h,
        json={
            "txn_date": "2026-10-16",
            "txn_type": "Credit",
            "module": "General",
            "category": "Client Advance",
            "description": "Direct receipt from buyer",
            "party_type": "client",
            "party_id": pm_env["client_id"],
            "payment_splits": [{"payment_account_id": bank1_id, "amount": 4000.0, "payment_mode": "UPI"}],
        },
    )
    assert c_res.status_code == 200
    assert db.query(models.GstInvoice).count() == 0
    assert db.query(models.Invoice).count() == 0
    c_bal = client.get(f"/financial-periods/entity-balances?entity_type=client&period_id={pid}", headers=h).json()["items"][0]
    assert c_bal["closing_balance"] == pytest.approx(11000.0)

    # 3. Outgo (1500) + Income (500) for Employee -> net recoverable 2000 + 1500 - 500 = 3000, zero Payrolls created
    e1 = client.post(
        "/ledger/multi-transactions",
        headers=h,
        json={
            "txn_date": "2026-10-17",
            "txn_type": "Debit",
            "module": "General",
            "category": "Staff Loan",
            "description": "Staff cash help",
            "party_type": "employee",
            "party_id": pm_env["emp_id"],
            "payment_splits": [{"payment_account_id": cash_id, "amount": 1500.0, "payment_mode": "Cash"}],
        },
    )
    e2 = client.post(
        "/ledger/multi-transactions",
        headers=h,
        json={
            "txn_date": "2026-10-18",
            "txn_type": "Credit",
            "module": "General",
            "category": "Staff Return",
            "description": "Staff cash return",
            "party_type": "employee",
            "party_id": pm_env["emp_id"],
            "payment_splits": [{"payment_account_id": cash_id, "amount": 500.0, "payment_mode": "Cash"}],
        },
    )
    assert e1.status_code == 200 and e2.status_code == 200
    assert db.query(models.Payroll).count() == 0
    e_bal = client.get(f"/financial-periods/entity-balances?entity_type=employee_advance&period_id={pid}", headers=h).json()["items"][0]
    assert e_bal["closing_balance"] == pytest.approx(3000.0)

    # 4. Edit Vendor multi-split group: change party to Other Party Y and amount to SBI 3000 only!
    put_res = client.put(
        f"/ledger/multi-transactions/{v_src_id}",
        headers=h,
        json={
            "txn_date": "2026-10-15",
            "txn_type": "Debit",
            "module": "General",
            "category": "Reassigned Expense",
            "description": "Reassigned to Other Party",
            "party_type": "other_party",
            "party_id": op_id,
            "payment_splits": [{"payment_account_id": bank1_id, "amount": 3000.0, "payment_mode": "NEFT"}],
        },
    )
    assert put_res.status_code == 200, put_res.text

    # Vendor payable must revert cleanly to 20,000 Cr; Other Party must become 3,000 Dr
    v_bal_after = client.get(f"/financial-periods/entity-balances?entity_type=vendor&period_id={pid}", headers=h).json()["items"][0]
    assert v_bal_after["closing_balance"] == pytest.approx(20000.0)
    op_bal_after = client.get(f"/financial-periods/entity-balances?entity_type=other_party&period_id={pid}", headers=h).json()["items"][0]
    assert op_bal_after["closing_balance"] == pytest.approx(3000.0)

    # Payment account balances recalculated cleanly (HDFC restored +5000 -> 30000; Cash restored +1000 -> 19000 - 1500 + 500 = 19000; SBI 50000 + 4000 - 3000 = 51000)
    assert _acc_bal(db, bank2_id) == pytest.approx(30000.0)
    assert _acc_bal(db, cash_id) == pytest.approx(19000.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(51000.0)

    # 5. Delete group reverses Other Party & SBI back cleanly
    del_res = client.delete(f"/ledger/multi-transactions/{v_src_id}?source_module=GENERAL", headers=h)
    assert del_res.status_code == 200, del_res.text
    op_bal_del = client.get(f"/financial-periods/entity-balances?entity_type=other_party&period_id={pid}", headers=h).json()["items"][0]
    assert op_bal_del["closing_balance"] == pytest.approx(0.0)
    assert _acc_bal(db, bank1_id) == pytest.approx(54000.0)


def test_general_income_category_seed_create_and_active_filter(pm_env):
    h = pm_env["headers"]
    db = pm_env["db"]

    # 1. Fetching General Income Category automatically seeds defaults when tenant has none
    res_seed = client.get("/config/items?category=General+Income+Category&status=Active", headers=h)
    assert res_seed.status_code == 200, res_seed.text
    seeded_names = [r["name"] for r in res_seed.json()]
    assert "Scrap & Waste Sale" in seeded_names
    assert "Miscellaneous Income" in seeded_names

    # 2. Creating custom active and inactive Income Categories persists with company_id and respects status filter
    res_add = client.post(
        "/config/items",
        headers=h,
        json={"category": "General Income Category", "name": "Husk Ash Income", "scope": "company", "status": "Active"},
    )
    assert res_add.status_code == 200, res_add.text
    created = res_add.json()
    assert created["company_id"] == 8811
    assert created["name"] == "Husk Ash Income"

    res_add_inact = client.post(
        "/config/items",
        headers=h,
        json={"category": "General Income Category", "name": "Old Dormant Income", "scope": "company", "status": "Inactive"},
    )
    assert res_add_inact.status_code == 200, res_add_inact.text

    res_active = client.get("/config/items?category=General+Income+Category&status=Active", headers=h)
    assert res_active.status_code == 200
    active_names = [r["name"] for r in res_active.json()]
    assert "Husk Ash Income" in active_names
    assert "Old Dormant Income" not in active_names

    res_all = client.get("/config/items?category=General+Income+Category", headers=h)
    assert res_all.status_code == 200
    all_names = [r["name"] for r in res_all.json()]
    assert "Husk Ash Income" in all_names
    assert "Old Dormant Income" in all_names
    assert db.query(models.AppConfiguration).filter(models.AppConfiguration.id == created["id"]).first() is not None
