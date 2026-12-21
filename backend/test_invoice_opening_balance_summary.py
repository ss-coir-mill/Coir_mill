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
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_inv_opening_bal.db"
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
def inv_bal_env():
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
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        org = models.Organization(organization_id=9501, org_name="OB Org", code="OBO", is_active=True)
        db.add(org)
        db.commit()

        comp = models.Company(id=9601, name="OB Coir Mill", organization_id=9501, status="Active", is_active=True)
        db.add(comp)
        db.commit()

        role = models.Role(
            name="OB Admin", code="OB_ADMIN", scope="company", organization_id=9501, is_active=True, status="Active"
        )
        db.add(role)
        db.commit()
        db.refresh(role)

        for p in db.query(models.Permission).all():
            if (p.scope or "").lower() != "system":
                db.add(models.RolePermission(role_id=role.id, permission_id=p.id))
        db.commit()

        user = models.User(
            username="ob_admin",
            hashed_password="x",
            role="company_admin",
            organization_id=9501,
            company_id=9601,
            is_active=True,
        )
        db.add(user)
        db.commit()
        db.refresh(user)

        db.add(
            models.UserRole(
                user_id=user.id,
                role_id=role.id,
                organization_id=9501,
                company_id=9601,
            )
        )
        db.add(
            models.Account(
                id=1,
                company_id=9601,
                name="Cash Drawer",
                type="Cash",
                opening_balance=100000.0,
                current_balance=100000.0,
                active=1,
            )
        )

        vendor = models.Vendor(id=11, company_id=9601, name="Coir Husk Traders", gstin="33AAACV1111A1Z5")
        # Deliberately give GstCustomer a different ID (55) than Client (22) to test canonical matching
        cl_entity = models.Client(
            id=22, company_id=9601, company_name="Green Earth Exports", gstin="33BBBCG2222B1Z8"
        )
        gst_cust = models.GstCustomer(
            id=55, company_id=9601, name_board="Green Earth Exports", gstin="33BBBCG2222B1Z8", state="Tamil Nadu"
        )
        db.add_all([vendor, cl_entity, gst_cust])
        db.commit()

        token = auth.create_access_token(
            {"sub": user.username, "role": user.role, "company_id": 9601, "organization_id": 9501}
        )
        headers = {"Authorization": f"Bearer {token}", "X-Company-Id": "9601"}
        yield {"db": db, "headers": headers, "vendor_id": 11, "client_id": 22, "gst_customer_id": 55}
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


def test_purchase_and_sales_invoice_opening_balance_summary_and_carry_forward(inv_bal_env):
    headers = inv_bal_env["headers"]
    db = inv_bal_env["db"]
    vid = inv_bal_env["vendor_id"]
    cid = inv_bal_env["client_id"]
    gc_id = inv_bal_env["gst_customer_id"]

    # 1. Create FY 2026-27 and set Opening Balances for Vendor (20,000 Cr) and Client (10,000 Dr)
    p_res = client.post(
        "/financial-periods",
        json={"name": "FY 2026-27", "start_date": "2026-04-01", "end_date": "2027-03-31", "fy_start_month": 4},
        headers=headers,
    )
    assert p_res.status_code == 200, p_res.text
    p1_id = p_res.json()["id"]

    r_vo = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "vendor", "entity_id": vid, "opening_balance": 20000.0, "balance_direction": "credit"},
        headers=headers,
    )
    assert r_vo.status_code == 200, r_vo.text

    r_co = client.post(
        f"/financial-periods/{p1_id}/opening-balances",
        json={"entity_type": "client", "entity_id": cid, "opening_balance": 10000.0, "balance_direction": "debit"},
        headers=headers,
    )
    assert r_co.status_code == 200, r_co.text

    # 2. First Vendor Purchase Invoice: Grand Total 8,000, Paid 2,000 -> Closing Payable 26,000 Cr
    pi1 = client.post(
        "/inventory/purchase-invoices",
        json={
            "invoice_no": "PINV-OB-1",
            "invoice_date": "10/04/2026",
            "vendor_id": vid,
            "subtotal": 8000.0,
            "taxable_amount": 8000.0,
            "grand_total": 8000.0,
            "paid_amount": 2000.0,
            "discount": 0.0,
            "balance_amount": 6000.0,
            "status": "Partial",
            "payment_account": "Cash Drawer",
            "payment_account_id": 1,
            "payment_method": "Cash",
            "items": [{"description": "Raw Husk", "primary_qty": 800, "primary_unit": "KG", "price_per_primary": 10.0, "amount": 8000.0}],
        },
        headers=headers,
    )
    assert pi1.status_code == 200, pi1.text
    pi1_data = pi1.json()
    assert pi1_data["grand_total"] == pytest.approx(8000.0)
    pb1 = pi1_data["period_balance"]
    assert pb1["opening_balance"] == pytest.approx(20000.0)
    assert pb1["other_invoices_total"] == pytest.approx(0.0)
    assert pb1["current_invoice_total"] == pytest.approx(8000.0)
    assert pb1["current_invoice_payments"] == pytest.approx(2000.0)
    assert pb1["closing_balance"] == pytest.approx(26000.0)
    assert pb1["closing_direction"] == "credit"

    # 3. Second Vendor Purchase Invoice: 5,000 Unpaid + later partial payment 1,500 -> Closing 29,500 Cr
    pi2 = client.post(
        "/inventory/purchase-invoices",
        json={
            "invoice_no": "PINV-OB-2",
            "invoice_date": "15/04/2026",
            "vendor_id": vid,
            "subtotal": 5000.0,
            "taxable_amount": 5000.0,
            "grand_total": 5000.0,
            "paid_amount": 0.0,
            "discount": 0.0,
            "balance_amount": 5000.0,
            "status": "Unpaid",
            "items": [{"description": "Brown Husk", "primary_qty": 500, "primary_unit": "KG", "price_per_primary": 10.0, "amount": 5000.0}],
        },
        headers=headers,
    )
    assert pi2.status_code == 200, pi2.text
    pi2_id = pi2.json()["id"]

    pay_v = client.post(
        f"/inventory/purchase-invoices/{pi2_id}/payments",
        json={"amount": 1500.0, "discount_amount": 0.0, "payment_account": "Cash Drawer", "payment_account_id": 1, "payment_mode": "Cash", "payment_date": "2026-04-16"},
        headers=headers,
    )
    assert pay_v.status_code == 200, pay_v.text

    pi2_get = client.get(f"/inventory/purchase-invoices/{pi2_id}", headers=headers)
    assert pi2_get.status_code == 200
    pb2 = pi2_get.json()["period_balance"]
    assert pb2["opening_balance"] == pytest.approx(20000.0)
    assert pb2["other_invoices_total"] == pytest.approx(8000.0)
    assert pb2["other_payments_total"] == pytest.approx(2000.0)
    assert pb2["previous_balance"] == pytest.approx(26000.0)
    assert pb2["current_invoice_total"] == pytest.approx(5000.0)
    assert pb2["current_invoice_payments"] == pytest.approx(1500.0)
    assert pb2["closing_balance"] == pytest.approx(29500.0)

    # 4. Client GST Invoice (with GstCustomer id 55 != Client id 22)
    gi = models.GstInvoice(
        company_id=9601,
        invoice_no="GINV-OB-1",
        date="20/04/2026",
        customer_id=gc_id,
        subtotal=5000.0,
        taxable_amount=5000.0,
        grand_total=5000.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=5000.0,
        status="Unpaid",
    )
    db.add(gi)
    db.commit()
    db.refresh(gi)

    gi_get = client.get(f"/sales/gst-invoices/{gi.id}", headers=headers)
    assert gi_get.status_code == 200, gi_get.text
    g_data = gi_get.json()
    assert g_data["grand_total"] == pytest.approx(5000.0)
    gpb = g_data["period_balance"]
    assert gpb is not None
    assert gpb["entity_id"] == cid
    assert gpb["opening_balance"] == pytest.approx(10000.0)
    assert gpb["current_invoice_total"] == pytest.approx(5000.0)
    assert gpb["closing_balance"] == pytest.approx(15000.0)
    assert gpb["closing_direction"] == "debit"

    # Record receipt 3,000 + discount 500 -> Closing Due 11,500 Dr
    pay_c = client.post(
        f"/sales/gst-invoices/{gi.id}/payments",
        json={"amount": 3000.0, "discount_amount": 500.0, "payment_account": "Cash Drawer", "payment_account_id": 1, "payment_mode": "Cash", "payment_date": "2026-04-21"},
        headers=headers,
    )
    assert pay_c.status_code == 200, pay_c.text

    gi_after = client.get(f"/sales/gst-invoices/{gi.id}", headers=headers)
    assert gi_after.status_code == 200
    gpb_after = gi_after.json()["period_balance"]
    assert gpb_after["current_invoice_payments"] == pytest.approx(3500.0)
    assert gpb_after["closing_balance"] == pytest.approx(11500.0)

    # 5. Closing FY 2026-27 auto-creates FY 2027-28 and carries forward balances
    close_res = client.post(
        f"/financial-periods/{p1_id}/close",
        json={"create_next_period": True, "next_period_name": "FY 2027-28"},
        headers=headers,
    )
    assert close_res.status_code == 200, close_res.text

    eb_client_p2 = client.get(
        "/financial-periods/entity-balances?entity_type=client&as_of_date=2027-04-15", headers=headers
    )
    assert eb_client_p2.status_code == 200
    assert eb_client_p2.json()["period"]["name"] == "FY 2027-28"
    c_item_p2 = [r for r in eb_client_p2.json()["items"] if r["entity_id"] == cid][0]
    assert c_item_p2["opening_balance"] == pytest.approx(11500.0)
    assert c_item_p2["opening_direction"] == "debit"

    eb_vendor_p2 = client.get(
        "/financial-periods/entity-balances?entity_type=vendor&as_of_date=2027-04-15", headers=headers
    )
    assert eb_vendor_p2.status_code == 200
    v_item_p2 = [r for r in eb_vendor_p2.json()["items"] if r["entity_id"] == vid][0]
    assert v_item_p2["opening_balance"] == pytest.approx(29500.0)
    assert v_item_p2["opening_direction"] == "credit"


def test_combined_opening_and_invoice_payment_allocation(inv_bal_env):
    """
    Continuing in FY 2027-28 (Client Opening 11,500 Dr, Vendor Opening 29,500 Cr):
    Verify combined Opening Balance + First Invoice FIFO allocation, overpayment guards,
    Daily Ledger non-duplication, Payment History visibility, and next-period carry-forward.
    """
    headers = inv_bal_env["headers"]
    db = inv_bal_env["db"]
    vid = inv_bal_env["vendor_id"]
    cid = inv_bal_env["client_id"]
    gc_id = inv_bal_env["gst_customer_id"]

    cash_before = db.query(models.Account).filter(models.Account.id == 1).first().current_balance

    # 1. Create Client First Invoice in FY 2027-28 (Grand Total 5,000, grand_total unchanged)
    gi_p2 = models.GstInvoice(
        company_id=9601,
        invoice_no="GINV-P2-1",
        date="10/04/2027",
        customer_id=gc_id,
        subtotal=5000.0,
        taxable_amount=5000.0,
        grand_total=5000.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=5000.0,
        status="Unpaid",
    )
    db.add(gi_p2)
    db.commit()
    db.refresh(gi_p2)

    # Without include_opening_balance, overpayment (> 5,000) must still return HTTP 400
    bad_pay = client.post(
        f"/sales/gst-invoices/{gi_p2.id}/payments",
        json={
            "amount": 13500.0,
            "discount_amount": 0.0,
            "payment_account": "Cash Drawer",
            "payment_account_id": 1,
            "payment_mode": "Cash",
            "payment_date": "2027-04-11",
        },
        headers=headers,
    )
    assert bad_pay.status_code == 400

    # With include_opening_balance=True (FIFO opening_first), 13,500 settles 11,500 Opening + 2,000 Invoice
    ok_pay = client.post(
        f"/sales/gst-invoices/{gi_p2.id}/payments",
        json={
            "amount": 13500.0,
            "discount_amount": 0.0,
            "payment_account": "Cash Drawer",
            "payment_account_id": 1,
            "payment_mode": "Cash",
            "payment_date": "2027-04-11",
            "include_opening_balance": True,
            "allocation_order": "opening_first",
        },
        headers=headers,
    )
    assert ok_pay.status_code == 200, ok_pay.text
    ok_data = ok_pay.json()
    assert ok_data["allocation"]["opening_paid"] == pytest.approx(11500.0)
    assert ok_data["allocation"]["invoice_paid"] == pytest.approx(2000.0)
    assert ok_data["invoice"]["grand_total"] == pytest.approx(5000.0)
    assert ok_data["invoice"]["paid_amount"] == pytest.approx(2000.0)
    assert ok_data["invoice"]["balance_amount"] == pytest.approx(3000.0)
    assert ok_data["invoice"]["status"] == "Partial"
    assert ok_data["period_balance"]["opening_settled"] == pytest.approx(11500.0)
    assert ok_data["period_balance"]["opening_remaining"] == pytest.approx(0.0)
    assert ok_data["period_balance"]["closing_balance"] == pytest.approx(3000.0)

    # Client invoice payment history lists both opening settlement and invoice payment
    c_hist = client.get(f"/sales/gst-invoices/{gi_p2.id}/payments", headers=headers)
    assert c_hist.status_code == 200
    c_rows = c_hist.json() if isinstance(c_hist.json(), list) else c_hist.json().get("payments", [])
    c_targets = {p["target"] for p in c_rows}
    assert "opening_balance" in c_targets
    assert "invoice" in c_targets

    # Daily Ledger has single non-duplicated entries for Opening Settlement (11,500) + Invoice Settlement (2,000)
    txns_c = (
        db.query(models.Transaction)
        .filter(models.Transaction.related_record_id == gi_p2.id, models.Transaction.module == "Sales")
        .all()
    )
    open_txns_c = [t for t in txns_c if t.source_module == "OPENING_BALANCE_SETTLEMENT"]
    inv_txns_c = [t for t in txns_c if t.source_module == "GST_INVOICE"]
    assert len(open_txns_c) == 1 and open_txns_c[0].amount == pytest.approx(11500.0)
    assert len(inv_txns_c) == 1 and inv_txns_c[0].amount == pytest.approx(2000.0)

    # 2. Vendor Purchase Invoice in FY 2027-28 (Opening 29,500 Cr + Invoice 5,000 = 34,500 Cr)
    pi_p2 = client.post(
        "/inventory/purchase-invoices",
        json={
            "invoice_no": "PINV-P2-1",
            "invoice_date": "12/04/2027",
            "vendor_id": vid,
            "subtotal": 5000.0,
            "taxable_amount": 5000.0,
            "grand_total": 5000.0,
            "paid_amount": 0.0,
            "discount": 0.0,
            "balance_amount": 5000.0,
            "status": "Unpaid",
            "items": [{"description": "Coir Fibre", "primary_qty": 500, "primary_unit": "KG", "price_per_primary": 10.0, "amount": 5000.0}],
        },
        headers=headers,
    )
    assert pi_p2.status_code == 200, pi_p2.text
    pi_p2_id = pi_p2.json()["id"]
    assert pi_p2.json()["grand_total"] == pytest.approx(5000.0)
    assert pi_p2.json()["period_balance"]["opening_remaining"] == pytest.approx(29500.0)
    assert pi_p2.json()["period_balance"]["closing_balance"] == pytest.approx(34500.0)

    # First payment: 10,000 toward opening only (< 29,500 opening due)
    v_pay1 = client.post(
        f"/inventory/purchase-invoices/{pi_p2_id}/payments",
        json={
            "amount": 10000.0,
            "discount_amount": 0.0,
            "payment_account": "Cash Drawer",
            "payment_account_id": 1,
            "payment_mode": "Cash",
            "payment_date": "2027-04-13",
            "include_opening_balance": True,
            "allocation_order": "opening_first",
        },
        headers=headers,
    )
    assert v_pay1.status_code == 200, v_pay1.text
    vp1 = v_pay1.json()
    assert vp1["allocation"]["opening_paid"] == pytest.approx(10000.0)
    assert vp1["allocation"]["invoice_paid"] == pytest.approx(0.0)
    assert vp1["invoice"]["paid_amount"] == pytest.approx(0.0)
    assert vp1["invoice"]["balance_amount"] == pytest.approx(5000.0)
    assert vp1["period_balance"]["opening_settled"] == pytest.approx(10000.0)
    assert vp1["period_balance"]["opening_remaining"] == pytest.approx(19500.0)
    assert vp1["period_balance"]["closing_balance"] == pytest.approx(24500.0)

    # Second payment: 24,500 clears remaining Opening (19,500) + full Invoice (5,000)
    v_pay2 = client.post(
        f"/inventory/purchase-invoices/{pi_p2_id}/payments",
        json={
            "amount": 24500.0,
            "discount_amount": 0.0,
            "payment_account": "Cash Drawer",
            "payment_account_id": 1,
            "payment_mode": "Cash",
            "payment_date": "2027-04-14",
            "include_opening_balance": True,
            "allocation_order": "opening_first",
        },
        headers=headers,
    )
    assert v_pay2.status_code == 200, v_pay2.text
    vp2 = v_pay2.json()
    assert vp2["allocation"]["opening_paid"] == pytest.approx(19500.0)
    assert vp2["allocation"]["invoice_paid"] == pytest.approx(5000.0)
    assert vp2["invoice"]["paid_amount"] == pytest.approx(5000.0)
    assert vp2["invoice"]["balance_amount"] == pytest.approx(0.0)
    assert vp2["invoice"]["status"] == "Paid"
    assert vp2["period_balance"]["opening_settled"] == pytest.approx(29500.0)
    assert vp2["period_balance"]["opening_remaining"] == pytest.approx(0.0)
    assert vp2["period_balance"]["closing_balance"] == pytest.approx(0.0)

    # Eligible Purchase Invoices includes refreshed period_balance and excludes now-paid PINV-P2-1
    elig_v = client.get(f"/inventory/vendors/{vid}/eligible-purchase-invoices", headers=headers)
    assert elig_v.status_code == 200
    assert elig_v.json()["period_balance"]["closing_balance"] == pytest.approx(0.0)
    assert all(inv["id"] != pi_p2_id for inv in elig_v.json()["invoices"])

    # Cash account balance net delta = +13,500 - 10,000 - 24,500 = -21,000
    db.expire_all()
    cash_after = db.query(models.Account).filter(models.Account.id == 1).first().current_balance
    assert cash_after == pytest.approx(cash_before + 13500.0 - 34500.0)

    # Carry forward FY 2027-28 -> FY 2028-29 (Client 3,000 Dr, Vendor 0.0)
    periods_payload = client.get("/financial-periods", headers=headers).json()
    periods = periods_payload if isinstance(periods_payload, list) else periods_payload["periods"]
    p2_id = [p["id"] for p in periods if p["name"] == "FY 2027-28"][0]
    c2 = client.post(
        f"/financial-periods/{p2_id}/close",
        json={"create_next_period": True, "next_period_name": "FY 2028-29"},
        headers=headers,
    )
    assert c2.status_code == 200, c2.text

    eb_c3 = client.get(
        "/financial-periods/entity-balances?entity_type=client&as_of_date=2028-04-15", headers=headers
    ).json()
    c_p3 = [r for r in eb_c3["items"] if r["entity_id"] == cid][0]
    assert c_p3["opening_balance"] == pytest.approx(3000.0)
    assert c_p3["opening_direction"] == "debit"

    eb_v3 = client.get(
        "/financial-periods/entity-balances?entity_type=vendor&as_of_date=2028-04-15", headers=headers
    ).json()
    v_p3 = [r for r in eb_v3["items"] if r["entity_id"] == vid][0]
    assert v_p3["opening_balance"] == pytest.approx(0.0)

