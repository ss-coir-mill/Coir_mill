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
