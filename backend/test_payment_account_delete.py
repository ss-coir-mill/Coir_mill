import datetime
import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(os.environ.get("TEST_PAY_ACC_DB", Path(__file__).parent / ".pytest_payment_accounts.db"))
if SCRATCH_DB.exists():
    SCRATCH_DB.unlink()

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
from tenant_db_manager import get_tenant_db, get_registry_db

client = TestClient(app)


@pytest.fixture(scope="module")
def acc_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=7701, code="PAYORG", org_name="Pay Test Org", is_active=True)
        comp = models.Company(id=7701, organization_id=7701, name="Pay Test Co", status="Active", is_active=True)
        db.add_all([org, comp])
        db.flush()

        role_del = models.Role(
            name="AccountDeleter",
            code="ACC_DELETER_7701",
            description="Can delete payment accounts",
            scope="company",
            organization_id=7701,
            company_id=7701,
            status="Active",
            is_active=True,
        )
        role_view = models.Role(
            name="AccountViewer",
            code="ACC_VIEWER_7701",
            description="View only",
            scope="company",
            organization_id=7701,
            company_id=7701,
            status="Active",
            is_active=True,
        )
        db.add_all([role_del, role_view])
        db.flush()

        for perm_code in ("ledger.accounts.view", "ledger.accounts.manage", "ledger.daily.view"):
            p = db.query(models.Permission).filter(models.Permission.permission_code == perm_code).first()
            assert p is not None, f"Missing permission {perm_code}"
            db.add(models.RolePermission(role_id=role_del.id, permission_id=p.id))

        view_p = db.query(models.Permission).filter(models.Permission.permission_code == "ledger.accounts.view").first()
        if view_p:
            db.add(models.RolePermission(role_id=role_view.id, permission_id=view_p.id))

        pwd = auth.get_password_hash("Pass123!")
        u_del = models.User(
            id=7711,
            username="pay_acc_deleter",
            hashed_password=pwd,
            role="Accountant",
            organization_id=7701,
            company_id=7701,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_view = models.User(
            id=7712,
            username="pay_acc_viewer",
            hashed_password=pwd,
            role="Viewer",
            organization_id=7701,
            company_id=7701,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_del, u_view])
        db.flush()

        db.add(models.UserRole(user_id=u_del.id, role_id=role_del.id, company_id=7701, is_active=True))
        db.add(models.UserRole(user_id=u_view.id, role_id=role_view.id, company_id=7701, is_active=True))
        db.commit()

        del_tok = auth.create_access_token(data={"sub": u_del.username})
        view_tok = auth.create_access_token(data={"sub": u_view.username})
        yield {
            "del_headers": {"Authorization": f"Bearer {del_tok}", "X-Company-ID": "7701"},
            "view_headers": {"Authorization": f"Bearer {view_tok}", "X-Company-ID": "7701"},
        }
    finally:
        app.dependency_overrides.pop(get_tenant_db, None)
        app.dependency_overrides.pop(get_registry_db, None)
        db.close()
        database.engine.dispose()
        if SCRATCH_DB.exists():
            SCRATCH_DB.unlink()


def test_delete_payment_account_preserves_transactions_and_fk_history(acc_env):
    del_hdrs = acc_env["del_headers"]
    view_hdrs = acc_env["view_headers"]

    db = database.SessionLocal()
    try:
        # Case A: Payment Account with existing Transaction (no DailyLedgerBalance FK row)
        acc_a = models.Account(company_id=7701, name="Cash Register A", type="Cash", opening_balance=1000.0, current_balance=1500.0, active=1)
        cfg_a = models.AppConfiguration(company_id=7701, category="Payment Account", name="Cash Register A", status="Active")
        txn_a = models.Transaction(
            company_id=7701,
            txn_date="2026-12-08",
            txn_type="Credit",
            module="Sales",
            category="Cash Sale",
            payment_account="Cash Register A",
            amount=500.0,
            description="Existing sale receipt",
        )

        # Case B: Payment Account with BOTH DailyLedgerBalance FK row AND existing Transaction
        acc_b = models.Account(company_id=7701, name="HDFC Main", type="Bank", opening_balance=5000.0, current_balance=4200.0, active=1)
        cfg_b = models.AppConfiguration(company_id=7701, category="Payment Account", name="HDFC Main", status="Active")
        db.add_all([acc_a, cfg_a, txn_a, acc_b, cfg_b])
        db.flush()

        bal_b = models.DailyLedgerBalance(
            organisation_id=7701,
            company_id=7701,
            account_id=acc_b.id,
            ledger_date=datetime.date(2026, 12, 8),
            opening_balance=5000.0,
            total_credit=0.0,
            total_debit=800.0,
            closing_balance=4200.0,
        )
        txn_b = models.Transaction(
            company_id=7701,
            txn_date="2026-12-08",
            txn_type="Debit",
            module="Purchase",
            category="Raw Material",
            payment_account="HDFC Main",
            amount=800.0,
            description="Existing purchase payment",
        )
        db.add_all([bal_b, txn_b])
        db.commit()

        acc_a_id, cfg_a_id, txn_a_id = acc_a.id, cfg_a.id, txn_a.id
        acc_b_id, cfg_b_id, bal_b_id, txn_b_id = acc_b.id, cfg_b.id, bal_b.id, txn_b.id
    finally:
        db.close()

    # Viewer without delete permission gets 403
    denied = client.post(
        "/config/payment-accounts/delete",
        json={"account_id": acc_a_id, "name": "Cash Register A"},
        headers=view_hdrs,
    )
    assert denied.status_code == 403

    # 1. Delete Case A via /config/payment-accounts/delete (even passing only account_id + name)
    res_a = client.post(
        "/config/payment-accounts/delete",
        json={"account_id": acc_a_id, "name": "Cash Register A"},
        headers=del_hdrs,
    )
    assert res_a.status_code == 200, res_a.text
    assert res_a.json()["preserved_existing_data"] is True

    # 2. Delete Case B via /config/payment-accounts/delete (has DailyLedgerBalance FK -> archived safely, no FK crash!)
    res_b = client.post(
        "/config/payment-accounts/delete",
        json={"account_id": acc_b_id, "name": "HDFC Main"},
        headers=del_hdrs,
    )
    assert res_b.status_code == 200, res_b.text
    assert res_b.json()["archived"] is True
    assert res_b.json()["preserved_existing_data"] is True

    # Both accounts disappear from active GET /ledger/accounts
    active_accs = client.get("/ledger/accounts", headers=del_hdrs).json()
    active_names = {a["name"] for a in active_accs}
    assert "Cash Register A" not in active_names
    assert "HDFC Main" not in active_names

    # Verify ZERO existing transactions or DailyLedgerBalance rows were deleted!
    db = database.SessionLocal()
    try:
        assert db.query(models.AppConfiguration).filter(models.AppConfiguration.id.in_([cfg_a_id, cfg_b_id])).count() == 0
        assert db.query(models.Account).filter(models.Account.id == acc_a_id).first() is None
        arch_b = db.query(models.Account).filter(models.Account.id == acc_b_id).first()
        assert arch_b is not None and arch_b.active == -1

        assert db.query(models.Transaction).filter(models.Transaction.id == txn_a_id).first() is not None
        assert db.query(models.Transaction).filter(models.Transaction.id == txn_b_id).first() is not None
        assert db.query(models.DailyLedgerBalance).filter(models.DailyLedgerBalance.id == bal_b_id).first() is not None
    finally:
        db.close()

    # 3. Also test /sync/delete on accounts with FK reference archives cleanly instead of failing
    db = database.SessionLocal()
    try:
        acc_c = models.Account(company_id=7701, name="Sync Archivable", type="Bank", active=1)
        db.add(acc_c)
        db.flush()
        bal_c = models.DailyLedgerBalance(
            organisation_id=7701,
            company_id=7701,
            account_id=acc_c.id,
            ledger_date=datetime.date(2026, 12, 8),
        )
        db.add(bal_c)
        db.commit()
        acc_c_id, bal_c_id = acc_c.id, bal_c.id
    finally:
        db.close()

    sync_res = client.post(
        "/sync/delete",
        json={"table": "accounts", "where": "id = ?", "where_args": [acc_c_id]},
        headers=del_hdrs,
    )
    assert sync_res.status_code == 200, sync_res.text

    db = database.SessionLocal()
    try:
        arch_c = db.query(models.Account).filter(models.Account.id == acc_c_id).first()
        assert arch_c is not None and arch_c.active == -1
        assert db.query(models.DailyLedgerBalance).filter(models.DailyLedgerBalance.id == bal_c_id).first() is not None
    finally:
        db.close()


def test_account_opening_balance_decimal_precision_and_recalc(acc_env):
    del_hdrs = acc_env["del_headers"]

    # Verify model definitions enforce 64-bit precision (DOUBLE on MySQL)
    assert models.Account.opening_balance.type.precision == 53
    assert models.Account.current_balance.type.precision == 53
    assert models.Transaction.amount.type.precision == 53

    # Create an account with exact decimal opening balance (380641.55)
    ins_res = client.post(
        "/sync/insert",
        json={
            "table": "accounts",
            "values": {
                "company_id": 7701,
                "name": "Indian Bank Test",
                "type": "Bank",
                "opening_balance": 380641.55,
                "current_balance": 380641.55,
                "active": 1,
            },
        },
        headers=del_hdrs,
    )
    assert ins_res.status_code == 200, ins_res.text
    acc_id = ins_res.json()["id"]

    # Update opening_balance via /sync/update -> server must recalculate current_balance cleanly
    upd_res = client.post(
        "/sync/update",
        json={
            "table": "accounts",
            "values": {"opening_balance": 380641.55},
            "where": "id = ?",
            "where_args": [acc_id],
        },
        headers=del_hdrs,
    )
    assert upd_res.status_code == 200, upd_res.text

    accs = client.get("/ledger/accounts", headers=del_hdrs).json()
    target = next(a for a in accs if a["id"] == acc_id)
    assert target["opening_balance"] == pytest.approx(380641.55, abs=1e-6)
    assert target["current_balance"] == pytest.approx(380641.55, abs=1e-6)

