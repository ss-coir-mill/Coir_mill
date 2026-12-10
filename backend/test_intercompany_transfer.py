import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_INTERCOMPANY_DB",
        Path(__file__).parent / ".pytest_intercompany_transfer.db",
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


def _grant_role_permissions(db, role_id: int, perm_codes: list[str]):
    for code in perm_codes:
        perm = (
            db.query(models.Permission)
            .filter(models.Permission.permission_code == code)
            .first()
        )
        assert perm is not None, f"Missing seeded permission {code}"
        exists = (
            db.query(models.RolePermission)
            .filter(
                models.RolePermission.role_id == role_id,
                models.RolePermission.permission_id == perm.id,
            )
            .first()
        )
        if not exists:
            db.add(models.RolePermission(role_id=role_id, permission_id=perm.id))
    db.commit()


@pytest.fixture(scope="module")
def ic_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.Transaction,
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

        org_a = models.Organization(
            organization_id=9101,
            org_name="Alpha Group",
            code="ALPH",
            is_active=True,
        )
        org_b = models.Organization(
            organization_id=9102,
            org_name="External Group",
            code="EXTG",
            is_active=True,
        )
        comp_1 = models.Company(
            id=9201,
            name="Alpha Coir",
            code="AC1",
            organization_id=9101,
            status="Active",
            is_active=True,
        )
        comp_2 = models.Company(
            id=9202,
            name="Beta Mills",
            code="BM2",
            organization_id=9101,
            status="Active",
            is_active=True,
        )
        comp_inactive = models.Company(
            id=9203,
            name="Closed Unit",
            code="CLU",
            organization_id=9101,
            status="Inactive",
            is_active=False,
        )
        comp_other_org = models.Company(
            id=9204,
            name="Foreign Fiber Ltd",
            code="FFL",
            organization_id=9102,
            status="Active",
            is_active=True,
        )
        db.add_all([org_a, org_b, comp_1, comp_2, comp_inactive, comp_other_org])
        db.commit()

        # Accounts in Company 1 and Company 2 (with confidential extra_data on Company 2)
        acc_c1_hdfc = models.Account(
            company_id=9201,
            name="HDFC Bank",
            type="Bank",
            opening_balance=10000.0,
            current_balance=10000.0,
            active=1,
            extra_data='{"account_number":"111122223333","ifsc":"HDFC0001"}',
        )
        acc_c2_cash = models.Account(
            company_id=9202,
            name="Petty Cash",
            type="Cash",
            opening_balance=4000.0,
            current_balance=4000.0,
            active=1,
            extra_data='{"secret_vault":"VAULT-99","account_number":"999988887777"}',
        )
        acc_c2_bank = models.Account(
            company_id=9202,
            name="SBI Secret Account",
            type="Bank",
            opening_balance=250000.0,
            current_balance=250000.0,
            active=1,
            extra_data='{"account_number":"SBI-TOP-SECRET","ifsc":"SBIN000999"}',
        )
        db.add_all([acc_c1_hdfc, acc_c2_cash, acc_c2_bank])
        db.commit()

        # Roles
        r_ic = models.Role(
            name="IC Accountant",
            code="IC_ACC",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        r_no_ic = models.Role(
            name="Standard Clerk",
            code="NO_IC",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        r_readonly = models.Role(
            name="ReadOnly",
            code="READONLY_IC",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        db.add_all([r_ic, r_no_ic, r_readonly])
        db.commit()

        _grant_role_permissions(
            db,
            r_ic.id,
            [
                "ledger.daily.view",
                "ledger.vouchers.create",
                "ledger.accounts.view",
                "ledger.accounts.set_default",
                "ledger.intercompany.transfer",
            ],
        )
        _grant_role_permissions(
            db,
            r_no_ic.id,
            [
                "ledger.daily.view",
                "ledger.vouchers.create",
                "ledger.accounts.view",
                "ledger.transfers.create",
            ],
        )
        _grant_role_permissions(
            db,
            r_readonly.id,
            [
                "ledger.daily.view",
                "ledger.accounts.view",
            ],
        )

        pwd = auth.get_password_hash("TestPass123!")
        u_ic = models.User(
            id=9301,
            username="ic_sender",
            hashed_password=pwd,
            role="Accountant",
            organization_id=9101,
            company_id=9201,
            is_active=True,
        )
        u_no_ic = models.User(
            id=9302,
            username="no_ic_clerk",
            hashed_password=pwd,
            role="Accountant",
            organization_id=9101,
            company_id=9201,
            is_active=True,
        )
        u_ro = models.User(
            id=9303,
            username="ro_viewer",
            hashed_password=pwd,
            role="ReadOnly",
            organization_id=9101,
            company_id=9201,
            is_active=True,
        )
        db.add_all([u_ic, u_no_ic, u_ro])
        db.commit()

        db.add_all([
            models.UserRole(user_id=9301, role_id=r_ic.id, company_id=9201, is_active=True),
            models.UserRole(user_id=9302, role_id=r_no_ic.id, company_id=9201, is_active=True),
            models.UserRole(user_id=9303, role_id=r_readonly.id, company_id=9201, is_active=True),
        ])
        db.commit()
        invalidate_permissions_cache()

        yield {
            "comp_1": comp_1,
            "comp_2": comp_2,
            "comp_inactive": comp_inactive,
            "comp_other_org": comp_other_org,
            "acc_c1_hdfc": acc_c1_hdfc,
            "acc_c2_cash": acc_c2_cash,
            "acc_c2_bank": acc_c2_bank,
            "u_ic_headers": {
                "Authorization": f"Bearer {auth.create_access_token({'sub': 'ic_sender'})}",
                "X-Company-Id": "9201",
            },
            "u_no_ic_headers": {
                "Authorization": f"Bearer {auth.create_access_token({'sub': 'no_ic_clerk'})}",
                "X-Company-Id": "9201",
            },
            "u_ro_headers": {
                "Authorization": f"Bearer {auth.create_access_token({'sub': 'ro_viewer'})}",
                "X-Company-Id": "9201",
            },
        }
    finally:
        db.close()
        app.dependency_overrides.pop(get_tenant_db, None)
        app.dependency_overrides.pop(get_registry_db, None)


def test_permission_registry_contains_intercompany_transfer():
    codes_list = [p.code for p in permission_registry.MASTER_PERMISSIONS]
    codes = set(codes_list)
    assert len(codes_list) == len(codes), "Duplicate codes found in MASTER_PERMISSIONS"
    for expected in (
        "ledger.vouchers.view",
        "ledger.accounts.create",
        "ledger.accounts.set_default",
        "ledger.accounts.delete",
        "ledger.intercompany.transfer",
        "ledger.reports.export",
        "lookup.general_expense_category.view",
        "lookup.general_expense_category.create",
        "lookup.general_expense_category.edit",
        "lookup.general_expense_category.status",
        "lookup.general_expense_category.delete",
        "lookup.general_income_category.view",
        "lookup.general_income_category.create",
        "lookup.general_income_category.edit",
        "lookup.general_income_category.status",
        "lookup.general_income_category.delete",
    ):
        assert expected in codes, f"Missing {expected} from MASTER_PERMISSIONS"
    assert "ledger.intercompany.transfer" in permission_registry.ROLE_PRESETS["super_admin"]["permissions"]
    assert "ledger.intercompany.transfer" in permission_registry.ROLE_PRESETS["admin"]["permissions"]
    assert "ledger.intercompany.transfer" in permission_registry.ROLE_PRESETS["accountant"]["permissions"]
    assert "ledger.intercompany.transfer" in permission_registry.ROLE_PRESETS["ceo"]["permissions"]
    assert "ledger.accounts.set_default" in permission_registry.ROLE_PRESETS["admin"]["permissions"]
    assert "ledger.accounts.set_default" in permission_registry.ROLE_PRESETS["accountant"]["permissions"]
    assert "ledger.intercompany.transfer" not in permission_registry.ROLE_PRESETS["read_only"]["permissions"]
    assert "ledger.accounts.set_default" not in permission_registry.ROLE_PRESETS["read_only"]["permissions"]
    assert "lookup.general_expense_category.view" in permission_registry.ROLE_PRESETS["read_only"]["permissions"]
    assert "lookup.general_expense_category.create" not in permission_registry.ROLE_PRESETS["read_only"]["permissions"]
    assert "ledger.intercompany.transfer" not in permission_registry.ROLE_PRESETS["worker"]["permissions"]


def test_intercompany_rbac_and_target_privacy(ic_env):
    # 1. User without ledger.intercompany.transfer (even with ledger.transfers.create) is blocked
    res_denied = client.get("/ledger/intercompany/targets", headers=ic_env["u_no_ic_headers"])
    assert res_denied.status_code == 403

    res_post_denied = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 9202,
            "source_account_id": ic_env["acc_c1_hdfc"].id,
            "amount": 500.0,
        },
        headers=ic_env["u_no_ic_headers"],
    )
    assert res_post_denied.status_code == 403

    # 2. ReadOnly user is blocked
    res_ro = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 9202,
            "source_account_id": ic_env["acc_c1_hdfc"].id,
            "amount": 500.0,
        },
        headers=ic_env["u_ro_headers"],
    )
    assert res_ro.status_code == 403

    # 3. Authorized user receives sibling company (bank-only) AND current company (for same-company
    # account-to-account transfer), still with ZERO balances/secrets for sibling company.
    res_targets = client.get("/ledger/intercompany/targets", headers=ic_env["u_ic_headers"])
    assert res_targets.status_code == 200, res_targets.text
    body = res_targets.json()
    company_ids = [c["id"] for c in body["companies"]]
    assert company_ids == [9202, 9201]
    assert body["companies"][0]["is_current_company"] is False
    assert body["companies"][1]["is_current_company"] is True
    target_accounts = body["companies"][0]["payment_accounts"]
    assert len(target_accounts) == 1
    assert target_accounts[0]["id"] == ic_env["acc_c2_bank"].id
    assert target_accounts[0]["name"] == "SBI Secret Account"
    assert target_accounts[0]["type"] == "Bank"
    assert set(target_accounts[0].keys()) == {
        "id",
        "name",
        "type",
        "is_default",
        "is_common_org",
        "common_account_key",
    }
    target_text = res_targets.text
    assert "250000" not in target_text
    assert "4000" not in target_text
    assert "SBI-TOP-SECRET" not in target_text
    assert "SBIN000999" not in target_text
    assert "VAULT-99" not in target_text
    assert "Petty Cash" not in [a["name"] for a in target_accounts]
    assert "current_balance" not in target_text
    assert "opening_balance" not in target_text


def test_intercompany_cross_org_and_self_transfer_rejected(ic_env):
    # Cross-org transfer rejected
    res_cross = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 9204,
            "source_account_id": ic_env["acc_c1_hdfc"].id,
            "amount": 1000.0,
        },
        headers=ic_env["u_ic_headers"],
    )
    assert res_cross.status_code == 403

    # Same-company transfer to the EXACT same account rejected
    res_self_same_acc = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 9201,
            "source_account_id": ic_env["acc_c1_hdfc"].id,
            "target_account_id": ic_env["acc_c1_hdfc"].id,
            "amount": 1000.0,
        },
        headers=ic_env["u_ic_headers"],
    )
    assert res_self_same_acc.status_code == 400


def test_intercompany_transfer_updates_both_company_ledgers_and_hides_target_balance(ic_env):
    # Foreign target account ID (belongs to Company 1, not Company 2) must be rejected
    res_bad_tgt = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 9202,
            "source_account_id": ic_env["acc_c1_hdfc"].id,
            "target_account_id": ic_env["acc_c1_hdfc"].id,
            "amount": 500.0,
        },
        headers=ic_env["u_ic_headers"],
    )
    assert res_bad_tgt.status_code == 404

    res = client.post(
        "/ledger/intercompany/transfer",
        json={
            "target_company_id": 9202,
            "source_account_id": ic_env["acc_c1_hdfc"].id,
            "target_account_id": ic_env["acc_c2_bank"].id,
            "target_account_name": "SBI Secret Account",
            "amount": 2500.0,
            "txn_date": "2026-12-08",
            "payment_mode": "NEFT",
            "notes": "Working capital support",
        },
        headers=ic_env["u_ic_headers"],
    )
    assert res.status_code == 200, res.text
    data = res.json()
    assert data["status"] == "completed"
    assert data["amount"] == 2500.0
    assert data["source_company_id"] == 9201
    assert data["target_company_id"] == 9202
    assert data["source_account_name"] == "HDFC Bank"
    assert data["source_new_balance"] == 7500.0
    assert data["target_account_id"] == ic_env["acc_c2_bank"].id
    assert data["target_account_name"] == "SBI Secret Account"

    # Target account balances & confidential bank details MUST NOT appear in response
    for forbidden_key in (
        "target_new_balance",
        "target_opening_balance",
        "target_accounts",
        "extra_data",
        "account_number",
        "ifsc",
    ):
        assert forbidden_key not in data
    assert "252500" not in res.text
    assert "250000" not in res.text
    assert "SBI-TOP-SECRET" not in res.text
    assert "SBIN000999" not in res.text

    db = database.SessionLocal()
    try:
        # Verify Company 1 account decreased & Debit ledger row created
        src_acc = db.query(models.Account).filter(
            models.Account.company_id == 9201,
            models.Account.name == "HDFC Bank",
        ).first()
        assert src_acc.current_balance == 7500.0

        src_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9201,
            models.Transaction.source_module == "INTERCOMPANY_TRANSFER",
        ).first()
        assert src_txn is not None
        assert src_txn.txn_type == "Debit"
        assert src_txn.module == "Inter-Company Transfer"
        assert src_txn.category == "Transfer Out"
        assert src_txn.subcategory == "Beta Mills"
        assert src_txn.payment_account == "HDFC Bank"
        assert src_txn.amount == 2500.0

        # Verify selected Company 2 Bank account increased & Credit ledger row created,
        # while Petty Cash remained untouched.
        tgt_acc = db.query(models.Account).filter(
            models.Account.company_id == 9202,
            models.Account.name == "SBI Secret Account",
        ).first()
        assert tgt_acc.current_balance == 252500.0

        tgt_cash = db.query(models.Account).filter(
            models.Account.company_id == 9202,
            models.Account.name == "Petty Cash",
        ).first()
        assert tgt_cash.current_balance == 4000.0

        tgt_txn = db.query(models.Transaction).filter(
            models.Transaction.company_id == 9202,
            models.Transaction.source_module == "INTERCOMPANY_TRANSFER",
        ).first()
        assert tgt_txn is not None
        assert tgt_txn.txn_type == "Credit"
        assert tgt_txn.module == "Inter-Company Transfer"
        assert tgt_txn.category == "Transfer In"
        assert tgt_txn.subcategory == "Alpha Coir"
        assert tgt_txn.payment_account == "SBI Secret Account"
        assert tgt_txn.amount == 2500.0
    finally:
        db.close()


def test_set_default_payment_account_and_uniqueness(ic_env):
    import json as _json

    # 1. Create SBI Main marked as default via POST /ledger/accounts
    res_sync = client.post(
        "/ledger/accounts",
        json=[
            {
                "name": "SBI Main",
                "type": "Bank",
                "opening_balance": 1500.0,
                "current_balance": 1500.0,
                "active": 1,
                "extra_data": _json.dumps({"account_type": "Bank", "is_default": True}),
            }
        ],
        headers=ic_env["u_ic_headers"],
    )
    assert res_sync.status_code == 200, res_sync.text
    sbi_row = res_sync.json()[0]
    sbi_id = sbi_row["id"]
    assert _json.loads(sbi_row["extra_data"])["is_default"] is True

    # 2. Unauthorized user without ledger.accounts.set_default / manage is blocked
    hdfc_id = ic_env["acc_c1_hdfc"].id
    res_denied = client.post(
        f"/ledger/accounts/{hdfc_id}/set-default",
        headers=ic_env["u_no_ic_headers"],
    )
    assert res_denied.status_code == 403

    # 3. Switch Default to HDFC Bank using POST /ledger/accounts/{id}/set-default
    res_def = client.post(
        f"/ledger/accounts/{hdfc_id}/set-default",
        headers=ic_env["u_ic_headers"],
    )
    assert res_def.status_code == 200, res_def.text
    assert res_def.json()["account_id"] == hdfc_id
    assert res_def.json()["is_default"] is True

    db = database.SessionLocal()
    try:
        hdfc_db = db.query(models.Account).filter(models.Account.id == hdfc_id).first()
        sbi_db = db.query(models.Account).filter(models.Account.id == sbi_id).first()
        assert _json.loads(hdfc_db.extra_data)["is_default"] is True
        assert _json.loads(sbi_db.extra_data)["is_default"] is False
    finally:
        db.close()

    # 3. Cannot mark another company's account as default from Company 1
    res_cross = client.post(
        f"/ledger/accounts/{ic_env['acc_c2_cash'].id}/set-default",
        headers=ic_env["u_ic_headers"],
    )
    assert res_cross.status_code == 404


def test_org_and_company_admin_backfill_and_role_permission_tree(ic_env):
    db = database.SessionLocal()
    try:
        r_org = models.Role(
            name="Organization Admin",
            code="ORG_ADMIN_CUSTOM",
            scope="organisation",
            organization_id=9101,
            status="Active",
            is_active=True,
        )
        r_comp = models.Role(
            name="Company Admin",
            code="COMP_ADMIN_CUSTOM",
            scope="company",
            organization_id=9101,
            company_id=9201,
            status="Active",
            is_active=True,
        )
        db.add_all([r_org, r_comp])
        db.commit()

        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        pwd = auth.get_password_hash("TestPass123!")
        u_org = models.User(
            id=9311,
            username="org_admin_user",
            hashed_password=pwd,
            role="Organization Admin",
            organization_id=9101,
            company_id=None,
            is_active=True,
        )
        u_comp = models.User(
            id=9312,
            username="comp_admin_user",
            hashed_password=pwd,
            role="Company Admin",
            organization_id=9101,
            company_id=None,
            is_active=True,
        )
        db.add_all([u_org, u_comp])
        db.commit()
        db.add_all([
            models.UserRole(user_id=9311, role_id=r_org.id, organization_id=9101, is_active=True),
            models.UserRole(user_id=9312, role_id=r_comp.id, company_id=9201, organization_id=9101, is_active=True),
        ])
        db.commit()
        invalidate_permissions_cache()

        org_headers = {
            "Authorization": f"Bearer {auth.create_access_token({'sub': 'org_admin_user'})}",
            "X-Company-Id": "9201",
        }
        comp_headers = {
            "Authorization": f"Bearer {auth.create_access_token({'sub': 'comp_admin_user'})}",
            "X-Company-Id": "9201",
        }

        # Verify GET /permissions returns intercompany + set_default + export + general lookups for Org & Company Admins
        for hdrs in (org_headers, comp_headers):
            res_p = client.get("/permissions", headers=hdrs)
            assert res_p.status_code == 200, res_p.text
            codes = {p["permission_code"] for p in res_p.json()}
            assert "ledger.intercompany.transfer" in codes
            assert "ledger.accounts.set_default" in codes
            assert "ledger.reports.export" in codes
            assert "lookup.general_expense_category.view" in codes
            assert "lookup.general_income_category.view" in codes

        # Verify /auth/me includes ledger.intercompany.transfer in active companies for Org & Company Users
        res_me = client.get("/auth/me", headers=org_headers)
        assert res_me.status_code == 200, res_me.text
        comps = res_me.json()["companies"]
        comp_9201 = next(c for c in comps if c["id"] == 9201)
        assert "ledger.intercompany.transfer" in comp_9201["permissions"]
    finally:
        db.close()
