import json
import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_INV_PAYMENT_BULK_DB",
        Path(__file__).parent / ".pytest_invoice_payment_bulk.db",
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
from services.invoice_payment_service import ensure_payment_management_schema
from tenant_db_manager import get_registry_db, get_tenant_db

client = TestClient(app)


def _grant_perms(db, role_id: int, perm_codes: list[str]):
    for code in perm_codes:
        perm = (
            db.query(models.Permission)
            .filter(models.Permission.permission_code == code)
            .first()
        )
        assert perm is not None, f"Missing permission {code}"
        if not (
            db.query(models.RolePermission)
            .filter(
                models.RolePermission.role_id == role_id,
                models.RolePermission.permission_id == perm.id,
            )
            .first()
        ):
            db.add(models.RolePermission(role_id=role_id, permission_id=perm.id))
    db.commit()


@pytest.fixture(scope="module")
def pay_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        ensure_payment_management_schema(db)
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.InvoicePayment,
            models.Transaction,
            models.Account,
            models.GstInvoiceItem,
            models.GstInvoice,
            models.GstCustomer,
            models.InvoiceItem,
            models.Invoice,
            models.Client,
            models.PurchaseInvoiceItem,
            models.PurchaseInvoice,
            models.RawMaterialPurchase,
            models.Product,
            models.ProductType,
            models.Vendor,
            models.UserRole,
            models.RolePermission,
            models.Role,
            models.User,
            models.Company,
            models.Organization,
        ):
            db.query(tbl).delete()
        db.commit()

        org = models.Organization(
            organization_id=9401,
            org_name="Payment Workflow Test Org",
            code="PWTO",
            is_active=True,
        )
        comp1 = models.Company(
            id=9411,
            name="Primary Mill",
            address="10 Mill Rd",
            gst="33PRIM1234A1Z1",
            organization_id=9401,
            status="Active",
            is_active=True,
        )
        comp2 = models.Company(
            id=9412,
            name="Other Tenant Mill",
            address="20 Other Rd",
            gst="33OTHR1234A1Z2",
            organization_id=9401,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp1, comp2])
        db.commit()

        r_mgr = models.Role(
            name="Finance & Billing Mgr",
            code="FIN_BILL_MGR",
            description="Full billing & payment access",
            organization_id=9401,
            company_id=9411,
            is_system_role=False,
        )
        r_view = models.Role(
            name="Billing Read Only",
            code="BILL_VIEWER",
            description="Viewer",
            organization_id=9401,
            company_id=9411,
            is_system_role=False,
        )
        db.add_all([r_mgr, r_view])
        db.commit()
        db.refresh(r_mgr)
        db.refresh(r_view)

        _grant_perms(
            db,
            r_mgr.id,
            [
                "purchases.orders.view",
                "purchases.orders.create",
                "purchases.orders.edit",
                "purchases.orders.cancel",
                "purchases.payments.disburse",
                "sales.invoices.view",
                "sales.invoices.create",
                "sales.invoices.edit",
                "sales.receipts.collect",
            ],
        )
        _grant_perms(db, r_view.id, ["purchases.orders.view", "sales.invoices.view"])

        pwd = auth.get_password_hash("Pass@123")
        u_mgr = models.User(
            id=9451,
            username="bill_mgr",
            hashed_password=pwd,
            role="Manager",
            organization_id=9401,
            company_id=9411,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_view = models.User(
            id=9452,
            username="bill_viewer",
            hashed_password=pwd,
            role="Viewer",
            organization_id=9401,
            company_id=9411,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_mgr, u_view])
        db.commit()
        db.add_all([
            models.UserRole(user_id=u_mgr.id, role_id=r_mgr.id, organization_id=9401, company_id=9411),
            models.UserRole(user_id=u_view.id, role_id=r_view.id, organization_id=9401, company_id=9411),
        ])
        db.commit()

        cash_acc = models.Account(
            company_id=9411,
            name="Main Cash",
            type="Cash",
            opening_balance=100000.0,
            current_balance=100000.0,
            active=1,
        )
        bank_acc = models.Account(
            company_id=9411,
            name="SBI Current A/C",
            type="Bank",
            opening_balance=200000.0,
            current_balance=200000.0,
            active=1,
        )
        other_acc = models.Account(
            company_id=9412,
            name="Other Company Cash",
            type="Cash",
            opening_balance=50000.0,
            current_balance=50000.0,
            active=1,
        )
        db.add_all([cash_acc, bank_acc, other_acc])
        db.commit()
        db.refresh(cash_acc)
        db.refresh(bank_acc)

        v1 = models.Vendor(company_id=9411, name="Vendor Alpha", state="Tamil Nadu")
        v2 = models.Vendor(company_id=9411, name="Vendor Beta", state="Tamil Nadu")
        v_other = models.Vendor(company_id=9412, name="Vendor OtherTenant", state="Tamil Nadu")
        c1 = models.Client(
            company_id=9411,
            company_name="Client One Exports",
            contact_person="Arun",
            phone="9000000011",
            address="Coimbatore",
            gstin="33CONE1234A1Z1",
            state="Tamil Nadu",
        )
        c2 = models.Client(
            company_id=9411,
            company_name="Client Two Traders",
            contact_person="Bala",
            phone="9000000022",
            address="Erode",
            gstin="33CTWO1234A1Z2",
            state="Tamil Nadu",
        )
        c_other = models.Client(
            company_id=9412,
            company_name="Client OtherTenant",
            contact_person="X",
            phone="9000000033",
            address="Salem",
            state="Tamil Nadu",
        )
        db.add_all([v1, v2, v_other, c1, c2, c_other])
        db.commit()
        for obj in (v1, v2, v_other, c1, c2, c_other):
            db.refresh(obj)

        gc1 = models.GstCustomer(
            company_id=9411,
            name_board="Client One Exports",
            gstin="33CONE1234A1Z1",
            state="Tamil Nadu",
            address="Coimbatore",
        )
        gc2 = models.GstCustomer(
            company_id=9411,
            name_board="Client Two Traders",
            gstin="33CTWO1234A1Z2",
            state="Tamil Nadu",
            address="Erode",
        )
        db.add_all([gc1, gc2])
        db.commit()
        db.refresh(gc1)
        db.refresh(gc2)

        mgr_tok = auth.create_access_token(
            {"sub": u_mgr.username, "user_id": u_mgr.id, "company_id": 9411, "organization_id": 9401}
        )
        view_tok = auth.create_access_token(
            {"sub": u_view.username, "user_id": u_view.id, "company_id": 9411, "organization_id": 9401}
        )
        yield {
            "db": db,
            "v1": v1,
            "v2": v2,
            "v_other": v_other,
            "c1": c1,
            "c2": c2,
            "c_other": c_other,
            "gc1": gc1,
            "gc2": gc2,
            "cash_acc": cash_acc,
            "bank_acc": bank_acc,
            "mgr_headers": {"Authorization": f"Bearer {mgr_tok}", "X-Company-Id": "9411"},
            "viewer_headers": {"Authorization": f"Bearer {view_tok}", "X-Company-Id": "9411"},
            "other_comp_headers": {"Authorization": f"Bearer {mgr_tok}", "X-Company-Id": "9412"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def test_standalone_purchase_invoice_and_individual_split_payments(pay_env):
    headers = pay_env["mgr_headers"]
    viewer_headers = pay_env["viewer_headers"]
    db = pay_env["db"]
    v1 = pay_env["v1"]
    bank_acc = pay_env["bank_acc"]

    # 1. Create standalone Purchase Invoice (purchase_id=None, paid_amount=0)
    res_create = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "invoice_no": "PINV-STAND-001",
            "invoice_date": "01/12/2026",
            "purchase_date": "01/12/2026",
            "vendor_id": v1.id,
            "subtotal": 10000.0,
            "grand_total": 10000.0,
            "paid_amount": 0.0,
            "discount": 0.0,
            "payment_method": "Cash",
            "items": [{"description": "Husk Lot 1", "primary_qty": 100, "price_per_primary": 100, "amount": 10000.0}],
        },
    )
    assert res_create.status_code == 200, res_create.text
    inv = res_create.json()
    assert inv["purchase_id"] is None
    assert inv["status"] == "Unpaid"
    assert inv["balance_amount"] == 10000.0

    # Zero payment at creation => 0 ledger rows
    txns_before = db.query(models.Transaction).filter(models.Transaction.source_record_id == inv["id"], models.Transaction.source_module == "PURCHASE_INVOICE").all()
    assert len(txns_before) == 0

    # Viewer is blocked (403) from making individual payment
    res_v = client.post(
        f"/inventory/purchase-invoices/{inv['id']}/payments",
        headers=viewer_headers,
        json={"amount": 1000.0, "payment_account": "SBI Current A/C", "payment_mode": "UPI"},
    )
    assert res_v.status_code == 403

    # 2. First partial individual payment: Rs.4,000 via UPI
    p1_payload = {
        "amount": 4000.0,
        "discount_amount": 0.0,
        "payment_date": "2026-12-02",
        "payment_account": "SBI Current A/C",
        "payment_mode": "UPI",
        "upi_id": "vendor@okicici",
        "reference_no": "UTR111",
        "remarks": "Part 1 UPI",
    }
    res_p1 = client.post(
        f"/inventory/purchase-invoices/{inv['id']}/payments",
        headers={**headers, "X-Idempotency-Key": "ind-p-1"},
        json=p1_payload,
    )
    assert res_p1.status_code == 200, res_p1.text
    d1 = res_p1.json()
    assert d1["invoice"]["status"] == "Partial"
    assert d1["invoice"]["paid_amount"] == 4000.0
    assert d1["invoice"]["balance_amount"] == 6000.0
    assert d1["ledger_transaction_id"] is not None

    # Idempotent replay with exact payload creates NO duplicate payment/ledger record
    res_p1_dup = client.post(
        f"/inventory/purchase-invoices/{inv['id']}/payments",
        headers={**headers, "X-Idempotency-Key": "ind-p-1"},
        json=p1_payload,
    )
    assert res_p1_dup.status_code == 200
    assert db.query(models.InvoicePayment).filter(models.InvoicePayment.invoice_id == inv["id"]).count() == 1

    # 3. Overpayment rejected (> Rs.6000)
    res_over = client.post(
        f"/inventory/purchase-invoices/{inv['id']}/payments",
        headers=headers,
        json={"amount": 6500.0, "payment_account": "SBI Current A/C", "payment_mode": "Bank Transfer"},
    )
    assert res_over.status_code == 400

    # 4. Second payment settling remaining balance with Rs.500 discount + Rs.5500 cheque
    res_p2 = client.post(
        f"/inventory/purchase-invoices/{inv['id']}/payments",
        headers={**headers, "X-Idempotency-Key": "ind-p-2"},
        json={
            "amount": 5500.0,
            "discount_amount": 500.0,
            "payment_date": "2026-12-03",
            "payment_account": "SBI Current A/C",
            "payment_mode": "Cheque",
            "cheque_no": "CHQ-8899",
            "cheque_date": "03/12/2026",
        },
    )
    assert res_p2.status_code == 200, res_p2.text
    d2 = res_p2.json()
    assert d2["invoice"]["status"] == "Paid"
    assert d2["invoice"]["balance_amount"] == 0.0

    # Payment history returns 2 separate records; bank balance decreased by 4000 + 5500 = 9500 (discount not deducted from bank)
    hist_res = client.get(f"/inventory/purchase-invoices/{inv['id']}/payments", headers=headers)
    assert hist_res.status_code == 200
    assert len(hist_res.json()) == 2
    db.expire_all()
    acc_ref = db.query(models.Account).filter(models.Account.id == bank_acc.id).first()
    assert round(acc_ref.current_balance, 2) == 190500.0

    # Attempting another payment on Paid invoice is rejected
    res_paid = client.post(
        f"/inventory/purchase-invoices/{inv['id']}/payments",
        headers=headers,
        json={"amount": 100.0, "payment_account": "SBI Current A/C"},
    )
    assert res_paid.status_code == 400


def test_purchase_bulk_payment_oldest_first_partial_discount_manual_and_rollback(pay_env):
    headers = pay_env["mgr_headers"]
    db = pay_env["db"]
    v1 = pay_env["v1"]
    v2 = pay_env["v2"]
    v_other = pay_env["v_other"]
    cash_acc = pay_env["cash_acc"]

    # Create 4 invoices for v1 across dates + 1 already Paid + 1 for v2 + 1 for v_other (comp2)
    p_old = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V1-OLD", invoice_date="01/11/2026", vendor_id=v1.id,
        grand_total=10000.0, paid_amount=0.0, discount=0.0, balance_amount=10000.0, status="Unpaid",
    )
    p_mid = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V1-MID", invoice_date="10/11/2026", vendor_id=v1.id,
        grand_total=15000.0, paid_amount=0.0, discount=0.0, balance_amount=15000.0, status="Unpaid",
    )
    p_new = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V1-NEW", invoice_date="20/11/2026", vendor_id=v1.id,
        grand_total=8000.0, paid_amount=0.0, discount=0.0, balance_amount=8000.0, status="Unpaid",
    )
    p_paid = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V1-PAID", invoice_date="05/11/2026", vendor_id=v1.id,
        grand_total=5000.0, paid_amount=5000.0, discount=0.0, balance_amount=0.0, status="Paid",
    )
    p_v2 = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V2-01", invoice_date="02/11/2026", vendor_id=v2.id,
        grand_total=4000.0, paid_amount=0.0, discount=0.0, balance_amount=4000.0, status="Unpaid",
    )
    p_other = models.PurchaseInvoice(
        company_id=9412, invoice_no="PINV-OTHER-01", invoice_date="02/11/2026", vendor_id=v_other.id,
        grand_total=4000.0, paid_amount=0.0, discount=0.0, balance_amount=4000.0, status="Unpaid",
    )
    db.add_all([p_old, p_mid, p_new, p_paid, p_v2, p_other])
    db.commit()
    for x in (p_old, p_mid, p_new, p_paid, p_v2, p_other):
        db.refresh(x)
        db.add(models.PurchaseInvoiceItem(company_id=x.company_id, purchase_invoice_id=x.id, s_no=1, description="Fibre", amount=x.grand_total))
    db.commit()

    # Check eligible list excludes Paid, v2, and comp2; sorted oldest-first
    elig_res = client.get(f"/inventory/vendors/{v1.id}/eligible-purchase-invoices", headers=headers)
    assert elig_res.status_code == 200
    elig = elig_res.json()["invoices"]
    assert [r["invoice_no"] for r in elig] == ["PINV-V1-OLD", "PINV-V1-MID", "PINV-V1-NEW"]

    # Mixed vendor rejection
    res_mix = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers=headers,
        json={
            "vendor_id": v1.id,
            "payment_account": "Main Cash",
            "payment_mode": "Cash",
            "allocations": [{"invoice_id": p_v2.id, "amount": 1000.0}],
        },
    )
    assert res_mix.status_code == 400

    # Scenario B + C: Rs.20,000 cash + Rs.1,000 discount:
    # 1) Cash Rs.20,000 oldest-first: p_old (10k) -> Paid (0 rem); p_mid (15k) -> Rs.10k cash (5k rem)
    # 2) Discount Rs.1,000 allocates backwards from last invoice with remaining balance -> p_new (8k rem) gets Rs.1,000 disc (7k rem)!
    b1_payload = {
        "vendor_id": v1.id,
        "total_payment_amount": 20000.0,
        "total_discount": 1000.0,
        "payment_date": "2026-12-05",
        "payment_account": "Main Cash",
        "payment_mode": "Cash",
    }
    res_b1 = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers={**headers, "X-Idempotency-Key": "bulk-v1-sc-bc"},
        json=b1_payload,
    )
    assert res_b1.status_code == 200, res_b1.text
    b1 = res_b1.json()
    assert b1["bulk_payment_ref"].startswith("BLK-")
    assert len(b1["payments"]) == 3  # p_old (10k pay), p_mid (10k pay), p_new (1k discount)
    by_inv = {p["invoice_id"]: p for p in b1["payments"]}
    assert by_inv[p_old.id]["amount"] == 10000.0
    assert by_inv[p_old.id]["discount_amount"] == 0.0
    assert by_inv[p_mid.id]["amount"] == 10000.0
    assert by_inv[p_mid.id]["discount_amount"] == 0.0
    assert by_inv[p_new.id]["amount"] == 0.0
    assert by_inv[p_new.id]["discount_amount"] == 1000.0

    # Replay with same idempotency key and payload does NOT create duplicates
    res_b1_replay = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers={**headers, "X-Idempotency-Key": "bulk-v1-sc-bc"},
        json=b1_payload,
    )
    assert res_b1_replay.status_code == 200
    assert db.query(models.InvoicePayment).filter(models.InvoicePayment.bulk_payment_ref == b1["bulk_payment_ref"]).count() == 3

    # Refresh eligible invoices -> p_old was removed cleanly, leaving p_mid (bal 5000) & p_new (bal 7000)
    elig_after = client.get(f"/inventory/vendors/{v1.id}/eligible-purchase-invoices", headers=headers).json()["invoices"]
    assert [(r["invoice_no"], r["outstanding_balance"], r["status"]) for r in elig_after] == [
        ("PINV-V1-MID", 5000.0, "Partial"),
        ("PINV-V1-NEW", 7000.0, "Unpaid"),
    ]

    # Scenario C pure discount settlement Rs.5,000 -> goes backwards to p_new first (last eligible with bal 7000)!
    txn_count_before = db.query(models.Transaction).filter(models.Transaction.source_record_id == p_new.id).count()
    res_disc_only = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers=headers,
        json={
            "vendor_id": v1.id,
            "total_payment_amount": 0.0,
            "total_discount": 7000.0,
            "payment_date": "2026-12-06",
            "payment_mode": "Cash",
        },
    )
    assert res_disc_only.status_code == 200, res_disc_only.text
    txn_count_after = db.query(models.Transaction).filter(models.Transaction.source_record_id == p_new.id).count()
    assert txn_count_after == txn_count_before  # zero cash ledger posting for discount!

    db.expire_all()
    p_new_db = db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == p_new.id).first()
    assert p_new_db.status == "Paid"
    assert p_new_db.balance_amount == 0.0

    # Scenario D manual allocation on remaining invoice p_mid (5000) + full clear
    res_man = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers=headers,
        json={
            "vendor_id": v1.id,
            "payment_date": "2026-12-07",
            "payment_account": "Main Cash",
            "payment_mode": "Bank Transfer",
            "allocations": [{"invoice_id": p_mid.id, "amount": 5000.0, "discount_amount": 0.0}],
        },
    )
    assert res_man.status_code == 200, res_man.text
    elig_final = client.get(f"/inventory/vendors/{v1.id}/eligible-purchase-invoices", headers=headers).json()["invoices"]
    assert elig_final == []

    # Check Main Cash balance: started at 100,000; deducted 20,000 (b1) + 5,000 (manual) = 75,000
    db.expire_all()
    cash_ref = db.query(models.Account).filter(models.Account.id == cash_acc.id).first()
    assert round(cash_ref.current_balance, 2) == 75000.0


def test_sales_gst_invoice_individual_order_link_and_client_bulk_payment(pay_env):
    headers = pay_env["mgr_headers"]
    db = pay_env["db"]
    c1 = pay_env["c1"]
    c2 = pay_env["c2"]
    gc1 = pay_env["gc1"]
    gc2 = pay_env["gc2"]
    bank_acc = pay_env["bank_acc"]

    # Create Sales Order SO-1 for Client 1 linked to GST Invoice GI-1 (with sale_order_date)
    so1 = models.Invoice(company_id=9411, client_id=c1.id, total_amount=10000.0, paid_amount=0.0, payment_status="Unpaid")
    db.add(so1)
    db.commit()
    db.refresh(so1)

    gi1 = models.GstInvoice(
        company_id=9411, sale_id=so1.id, invoice_no="INV-C1-001", date="01/12/2026", sale_order_date="28/11/2026",
        customer_id=gc1.id, grand_total=10000.0, paid_amount=0.0, discount=0.0, balance_amount=10000.0, status="Unpaid",
    )
    gi2 = models.GstInvoice(
        company_id=9411, sale_id=None, invoice_no="INV-C1-002", date="05/12/2026",
        customer_id=gc1.id, grand_total=12000.0, paid_amount=2000.0, discount=0.0, balance_amount=10000.0, status="Partial",
    )
    gi_paid = models.GstInvoice(
        company_id=9411, sale_id=None, invoice_no="INV-C1-PAID", date="02/12/2026",
        customer_id=gc1.id, grand_total=5000.0, paid_amount=5000.0, discount=0.0, balance_amount=0.0, status="Paid",
    )
    gi_c2 = models.GstInvoice(
        company_id=9411, sale_id=None, invoice_no="INV-C2-001", date="03/12/2026",
        customer_id=gc2.id, grand_total=7000.0, paid_amount=0.0, discount=0.0, balance_amount=7000.0, status="Unpaid",
    )
    db.add_all([gi1, gi2, gi_paid, gi_c2])
    db.commit()
    for g in (gi1, gi2, gi_paid, gi_c2):
        db.refresh(g)
        db.add(models.GstInvoiceItem(company_id=9411, invoice_id=g.id, s_no=1, description="Coir Pith", amount=g.grand_total))
    db.commit()

    # 1. Sales Order payment associates cleanly with GI-1 without creating duplicate ledger txns
    res_so = client.post(
        f"/sales/orders/{so1.id}/payment",
        headers=headers,
        json={
            "amount": 4000.0,
            "payment_date": "2026-12-06",
            "payment_account": "SBI Current A/C",
            "payment_mode": "UPI",
            "upi_id": "coirmill@sbi",
        },
    )
    assert res_so.status_code == 200, res_so.text
    assert res_so.json()["invoice"]["id"] == gi1.id
    assert res_so.json()["invoice"]["balance_amount"] == 6000.0
    db.expire_all()
    so1_db = db.query(models.Invoice).filter(models.Invoice.id == so1.id).first()
    assert so1_db.paid_amount == 4000.0
    assert so1_db.payment_status == "Partial"
    assert db.query(models.Transaction).filter(models.Transaction.source_module == "GST_INVOICE", models.Transaction.source_record_id == gi1.id).count() == 1

    # 2. Eligible GST invoices for Client 1: GI-1 (bal 6000) & GI-2 (bal 10000); excludes Paid & Client 2
    elig_c1 = client.get(f"/sales/clients/{c1.id}/eligible-gst-invoices", headers=headers).json()["invoices"]
    assert [(r["invoice_no"], r["outstanding_balance"]) for r in elig_c1] == [
        ("INV-C1-001", 6000.0),
        ("INV-C1-002", 10000.0),
    ]

    # 3. Bulk Sales Payment Rs.16,000 oldest-first settles both GI-1 & GI-2 with separate InvoicePayment & Credit txns!
    bal_before = db.query(models.Account).filter(models.Account.id == bank_acc.id).first().current_balance
    res_sbulk = client.post(
        "/sales/gst-invoices/bulk-payment",
        headers={**headers, "X-Idempotency-Key": "sales-bulk-c1"},
        json={
            "client_id": c1.id,
            "total_payment_amount": 16000.0,
            "payment_date": "2026-12-08",
            "payment_account": "SBI Current A/C",
            "payment_mode": "Bank Transfer",
        },
    )
    assert res_sbulk.status_code == 200, res_sbulk.text
    sb = res_sbulk.json()
    assert len(sb["payments"]) == 2
    db.expire_all()
    assert db.query(models.GstInvoice).filter(models.GstInvoice.id == gi1.id).first().status == "Paid"
    assert db.query(models.GstInvoice).filter(models.GstInvoice.id == gi2.id).first().status == "Paid"
    assert db.query(models.Invoice).filter(models.Invoice.id == so1.id).first().payment_status == "Paid"
    bal_after = db.query(models.Account).filter(models.Account.id == bank_acc.id).first().current_balance
    assert round(bal_after - bal_before, 2) == 16000.0

    # Eligible list is now empty for Client 1, while historical invoices remain intact
    assert client.get(f"/sales/clients/{c1.id}/eligible-gst-invoices", headers=headers).json()["invoices"] == []
    assert len(client.get(f"/sales/gst-invoices/{gi1.id}/payments", headers=headers).json()) == 2


def test_bulk_eligibility_excludes_uninvoiced_drafts_invalid_and_edit_protects_history(pay_env):
    headers = pay_env["mgr_headers"]
    db = pay_env["db"]
    v2 = pay_env["v2"]
    c2 = pay_env["c2"]
    gc2 = pay_env["gc2"]
    cash_acc = pay_env["cash_acc"]

    # 1. RawMaterialPurchase WITHOUT any PurchaseInvoice must NEVER appear in Purchase Bulk Payment
    raw_only = models.RawMaterialPurchase(
        company_id=9411,
        vendor_id=v2.id,
        supplier=v2.name,
        quantity_primary=500.0,
        price_per_unit=10.0,
        cost=5000.0,
        paid_amount=0.0,
        payment_status="Unpaid",
    )
    db.add(raw_only)
    # Invalid / Draft / Deleted / Itemless PurchaseInvoices must also be excluded
    pinv_draft = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V2-DRAFT", invoice_date="01/12/2026", vendor_id=v2.id,
        grand_total=3000.0, paid_amount=0.0, balance_amount=3000.0, status="Draft",
    )
    pinv_no_no = models.PurchaseInvoice(
        company_id=9411, invoice_no="", invoice_date="01/12/2026", vendor_id=v2.id,
        grand_total=3000.0, paid_amount=0.0, balance_amount=3000.0, status="Unpaid",
    )
    pinv_no_items = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V2-EMPTY", invoice_date="01/12/2026", vendor_id=v2.id,
        grand_total=3000.0, paid_amount=0.0, balance_amount=3000.0, status="Unpaid",
    )
    pinv_real = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-V2-VALID", invoice_date="02/12/2026", vendor_id=v2.id,
        grand_total=5000.0, paid_amount=0.0, discount=500.0, balance_amount=4500.0, status="Unpaid",
    )
    db.add_all([pinv_draft, pinv_no_no, pinv_no_items, pinv_real])
    db.commit()
    for x in (pinv_draft, pinv_no_no, pinv_real):
        db.refresh(x)
        db.add(models.PurchaseInvoiceItem(company_id=9411, purchase_invoice_id=x.id, s_no=1, description="Coir Fibre", amount=x.grand_total))
    db.refresh(pinv_no_items)
    db.commit()

    elig_v2 = client.get(f"/inventory/vendors/{v2.id}/eligible-purchase-invoices", headers=headers).json()["invoices"]
    # p_v2 from earlier test + pinv_real; raw_only, draft, empty invoice_no, itemless excluded!
    elig_nos = [r["invoice_no"] for r in elig_v2]
    assert "PINV-V2-VALID" in elig_nos
    assert "PINV-V2-DRAFT" not in elig_nos
    assert "PINV-V2-EMPTY" not in elig_nos
    assert all(r["invoice_no"] for r in elig_v2)

    # 2. Sales Order WITHOUT any GstInvoice, Draft GstInvoice, and Itemless GstInvoice must NEVER appear
    so_uninvoiced = models.Invoice(company_id=9411, client_id=c2.id, total_amount=9000.0, paid_amount=0.0, payment_status="Unpaid")
    gi_draft = models.GstInvoice(
        company_id=9411, invoice_no="INV-C2-DRAFT", date="01/12/2026",
        customer_id=gc2.id, grand_total=4000.0, paid_amount=0.0, discount=0.0, balance_amount=4000.0, status="Draft",
    )
    gi_empty = models.GstInvoice(
        company_id=9411, invoice_no="INV-C2-EMPTY", date="01/12/2026",
        customer_id=gc2.id, grand_total=4000.0, paid_amount=0.0, discount=0.0, balance_amount=4000.0, status="Unpaid",
    )
    db.add_all([so_uninvoiced, gi_draft, gi_empty])
    db.commit()
    db.refresh(gi_draft)
    db.add(models.GstInvoiceItem(company_id=9411, invoice_id=gi_draft.id, s_no=1, description="Pith", amount=4000.0))
    db.commit()

    elig_c2 = client.get(f"/sales/clients/{c2.id}/eligible-gst-invoices", headers=headers).json()["invoices"]
    assert [r["invoice_no"] for r in elig_c2] == ["INV-C2-001"]

    # 3. Record individual payment on PINV-V2-VALID, then verify Edit protects recorded payment history
    pay_res = client.post(
        f"/inventory/purchase-invoices/{pinv_real.id}/payments",
        headers={**headers, "X-Idempotency-Key": "edit-prot-1"},
        json={"amount": 1500.0, "discount_amount": 500.0, "payment_account": cash_acc.name, "payment_mode": "Cash", "payment_date": "2026-12-08"},
    )
    assert pay_res.status_code == 200, pay_res.text

    get_pinv = client.get(f"/inventory/purchase-invoices/{pinv_real.id}", headers=headers)
    assert get_pinv.status_code == 200
    assert get_pinv.json()["recorded_payment_total"] == 1500.0
    assert get_pinv.json()["recorded_discount_total"] == 500.0

    # Reducing paid_amount below recorded payment history (1500) must be rejected (400)
    bad_edit = client.put(
        f"/inventory/purchase-invoices/{pinv_real.id}",
        headers=headers,
        json={"paid_amount": 500.0, "discount": 500.0, "grand_total": 5000.0, "payment_account": cash_acc.name},
    )
    assert bad_edit.status_code == 400

    # Metadata edit preserving financial totals succeeds cleanly & creates NO duplicate ledger entries
    txn_cnt_before = db.query(models.Transaction).filter(models.Transaction.source_record_id == pinv_real.id, models.Transaction.source_module == "PURCHASE_INVOICE").count()
    good_edit = client.put(
        f"/inventory/purchase-invoices/{pinv_real.id}",
        headers=headers,
        json={"remarks": "Updated delivery note", "paid_amount": 1500.0, "discount": 1000.0, "grand_total": 5000.0, "payment_account": cash_acc.name},
    )
    assert good_edit.status_code == 200, good_edit.text
    assert good_edit.json()["id"] == pinv_real.id
    assert good_edit.json()["remarks"] == "Updated delivery note"
    assert good_edit.json()["balance_amount"] == 2500.0
    txn_cnt_after = db.query(models.Transaction).filter(models.Transaction.source_record_id == pinv_real.id, models.Transaction.source_module == "PURCHASE_INVOICE").count()
    assert txn_cnt_after == txn_cnt_before

    # 4. Sales GST Invoice GET/PUT + Payment History Protection + Bulk per-invoice discount
    gi_c2_id = elig_c2[0]["id"]
    s_pay = client.post(
        f"/sales/gst-invoices/{gi_c2_id}/payments",
        headers={**headers, "X-Idempotency-Key": "gi-c2-p1"},
        json={"amount": 2000.0, "discount_amount": 200.0, "payment_account": "SBI Current A/C", "payment_mode": "UPI", "payment_date": "2026-12-08"},
    )
    assert s_pay.status_code == 200, s_pay.text

    get_gi = client.get(f"/sales/gst-invoices/{gi_c2_id}", headers=headers)
    assert get_gi.status_code == 200
    assert get_gi.json()["recorded_payment_total"] == 2000.0
    assert get_gi.json()["recorded_discount_total"] == 200.0

    # Reducing grand_total below settled (2200) or paid_amount below 2000 fails (400)
    bad_gi_edit = client.put(
        f"/sales/gst-invoices/{gi_c2_id}",
        headers=headers,
        json={"paid_amount": 1000.0, "discount": 200.0, "grand_total": 7000.0},
    )
    assert bad_gi_edit.status_code == 400

    ok_gi_edit = client.put(
        f"/sales/gst-invoices/{gi_c2_id}",
        headers=headers,
        json={"remarks": "Verified C2 GST edit", "paid_amount": 2000.0, "discount": 200.0, "grand_total": 7000.0},
    )
    assert ok_gi_edit.status_code == 200, ok_gi_edit.text
    assert ok_gi_edit.json()["remarks"] == "Verified C2 GST edit"
    assert ok_gi_edit.json()["balance_amount"] == 4800.0

    # Verify remaining C2 bulk eligibility reflects existing_discount=200 and remaining 4800,
    # then apply per-invoice new discount (300) + payment (4500) to settle without double counting!
    elig_c2_after = client.get(f"/sales/clients/{c2.id}/eligible-gst-invoices", headers=headers).json()["invoices"]
    assert len(elig_c2_after) == 1
    assert elig_c2_after[0]["existing_discount"] == 200.0
    assert elig_c2_after[0]["outstanding_balance"] == 4800.0

    # Trying payment + new discount > 4800 must fail
    over_alloc = client.post(
        "/sales/gst-invoices/bulk-payment",
        headers=headers,
        json={
            "client_id": c2.id,
            "payment_account": "SBI Current A/C",
            "payment_mode": "UPI",
            "allocations": [{"invoice_id": gi_c2_id, "amount": 4600.0, "discount_amount": 300.0}],
        },
    )
    assert over_alloc.status_code == 400

    exact_alloc = client.post(
        "/sales/gst-invoices/bulk-payment",
        headers=headers,
        json={
            "client_id": c2.id,
            "payment_account": "SBI Current A/C",
            "payment_mode": "UPI",
            "allocations": [{"invoice_id": gi_c2_id, "amount": 4500.0, "discount_amount": 300.0}],
        },
    )
    assert exact_alloc.status_code == 200, exact_alloc.text
    assert exact_alloc.json()["invoices"][0]["status"] == "Paid"
    assert exact_alloc.json()["invoices"][0]["discount"] == 500.0  # 200 existing + 300 new
    assert exact_alloc.json()["invoices"][0]["balance_amount"] == 0.0


def test_bulk_discount_allocation_last_eligible_and_full_payment_rejection(pay_env):
    """
    Verifies exact Bulk Payment Discount Allocation Priority:
    - Example: [5000, 3000, 2000] + Rs.8,000 payment + Rs.2,000 discount -> INV-003 receives Rs.2,000 discount!
    - Spillover backwards: [5000, 3000, 2000] + Rs.4,000 payment + Rs.3,000 discount -> INV-003 gets Rs.2,000 disc, INV-002 gets Rs.1,000 disc!
    - Rejects discount cleanly (HTTP 400) if all selected invoices are already fully paid by payment amount.
    """
    from services.invoice_payment_service import allocate_oldest_first_paise, to_paise

    # 1. Exact example: [5000, 3000, 2000], pay 8000, disc 2000 -> pay [5000, 3000, 0], disc [0, 0, 2000]
    pairs_ex = allocate_oldest_first_paise(
        [to_paise(5000), to_paise(3000), to_paise(2000)],
        to_paise(8000),
        to_paise(2000),
    )
    assert pairs_ex == [
        (to_paise(5000), 0),
        (to_paise(3000), 0),
        (0, to_paise(2000)),
    ]

    # 2. Spillover backwards: [5000, 3000, 2000], pay 4000, disc 3000 -> pay [4000, 0, 0], disc [0, 1000, 2000]
    pairs_spill = allocate_oldest_first_paise(
        [to_paise(5000), to_paise(3000), to_paise(2000)],
        to_paise(4000),
        to_paise(3000),
    )
    assert pairs_spill == [
        (to_paise(4000), 0),
        (0, to_paise(1000)),
        (0, to_paise(2000)),
    ]

    # 3. End-to-end API: create 3 unpaid invoices for vendor 1 (5000, 3000, 2000)
    headers = pay_env["mgr_headers"]
    db = pay_env["db"]
    v1 = pay_env["v1"]
    inv1 = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-D-001", invoice_date="01/12/2026", vendor_id=v1.id,
        grand_total=5000.0, paid_amount=0.0, discount=0.0, balance_amount=5000.0, status="Unpaid",
    )
    inv2 = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-D-002", invoice_date="05/12/2026", vendor_id=v1.id,
        grand_total=3000.0, paid_amount=0.0, discount=0.0, balance_amount=3000.0, status="Unpaid",
    )
    inv3 = models.PurchaseInvoice(
        company_id=9411, invoice_no="PINV-D-003", invoice_date="10/12/2026", vendor_id=v1.id,
        grand_total=2000.0, paid_amount=0.0, discount=0.0, balance_amount=2000.0, status="Unpaid",
    )
    db.add_all([inv1, inv2, inv3])
    db.commit()
    for x in (inv1, inv2, inv3):
        db.refresh(x)
        db.add(models.PurchaseInvoiceItem(company_id=9411, purchase_invoice_id=x.id, s_no=1, description="Coir", amount=x.grand_total))
    db.commit()

    # 3a. Attempting Rs.10,000 payment (fully clears all 3) + Rs.500 discount -> rejected cleanly (400)!
    res_reject = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers=headers,
        json={
            "vendor_id": v1.id,
            "total_payment_amount": 10000.0,
            "total_discount": 500.0,
            "payment_date": "2026-12-14",
            "payment_account": "Main Cash",
            "payment_mode": "Cash",
        },
    )
    assert res_reject.status_code == 400
    assert "already fully paid" in res_reject.json()["detail"].lower()

    # 3b. Rs.8,000 payment + Rs.2,000 discount -> inv1 gets 5k cash, inv2 gets 3k cash, inv3 gets 2k discount!
    res_ok = client.post(
        "/inventory/purchase-invoices/bulk-payment",
        headers={**headers, "X-Idempotency-Key": "bulk-disc-prio-ex"},
        json={
            "vendor_id": v1.id,
            "total_payment_amount": 8000.0,
            "total_discount": 2000.0,
            "payment_date": "2026-12-14",
            "payment_account": "Main Cash",
            "payment_mode": "Cash",
        },
    )
    assert res_ok.status_code == 200, res_ok.text
    by_id = {p["invoice_id"]: p for p in res_ok.json()["payments"]}
    assert by_id[inv1.id]["amount"] == 5000.0 and by_id[inv1.id]["discount_amount"] == 0.0
    assert by_id[inv2.id]["amount"] == 3000.0 and by_id[inv2.id]["discount_amount"] == 0.0
    assert by_id[inv3.id]["amount"] == 0.0 and by_id[inv3.id]["discount_amount"] == 2000.0

    # Verify history reports exact invoice number and discount on INV-003
    hist = client.get(f"/inventory/purchase-invoices/bulk-payments?vendor_id={v1.id}", headers=headers).json()
    match_batch = next(h for h in hist if h["bulk_payment_ref"] == res_ok.json()["bulk_payment_ref"])
    entries_by_no = {e["invoice_number"]: e for e in match_batch["entries"]}
    assert entries_by_no["PINV-D-001"]["discount_applied"] == 0.0
    assert entries_by_no["PINV-D-002"]["discount_applied"] == 0.0
    assert entries_by_no["PINV-D-003"]["discount_applied"] == 2000.0


def test_delete_purchase_with_linked_invoice_and_payments(pay_env):
    """
    Verifies deleting a RawMaterialPurchase that has a linked PurchaseInvoice,
    PurchaseInvoiceItem, and InvoicePayment succeeds cleanly via BOTH REST DELETE
    and /sync/delete/raw_material_purchases without FK constraint failures,
    and reverses product stock & account balance accurately.
    """
    headers = pay_env["mgr_headers"]
    db = pay_env["db"]
    v1 = pay_env["v1"]
    cash_acc = pay_env["cash_acc"]

    prod = models.Product(
        company_id=9411,
        name="Husk Delete Test",
        primary_unit="KG",
        stock_primary=50.0,
    )
    db.add(prod)
    db.commit()
    db.refresh(prod)

    def _create_purchase_with_paid_invoice(inv_no: str, idem: str):
        pur = models.RawMaterialPurchase(
            company_id=9411,
            product_id=prod.id,
            vendor_id=v1.id,
            supplier=v1.name,
            quantity_primary=100.0,
            unit_type="KG",
            price_per_unit=10.0,
            cost=1000.0,
            paid_amount=0.0,
            payment_status="Unpaid",
        )
        prod.stock_primary += 100.0
        db.add(pur)
        db.commit()
        db.refresh(pur)

        res_inv = client.post(
            "/inventory/purchase-invoices",
            headers=headers,
            json={
                "purchase_id": pur.id,
                "invoice_no": inv_no,
                "invoice_date": "14/12/2026",
                "vendor_id": v1.id,
                "subtotal": 1000.0,
                "grand_total": 1000.0,
                "paid_amount": 0.0,
                "items": [{"product_id": prod.id, "description": prod.name, "primary_qty": 100.0, "price_per_primary": 10.0, "amount": 1000.0}],
            },
        )
        assert res_inv.status_code == 200, res_inv.text
        pinv_id = res_inv.json()["id"]

        res_pay = client.post(
            f"/inventory/purchase-invoices/{pinv_id}/payments",
            headers={**headers, "X-Idempotency-Key": idem},
            json={"amount": 400.0, "payment_date": "2026-12-14", "payment_account": cash_acc.name, "payment_mode": "Cash"},
        )
        assert res_pay.status_code == 200, res_pay.text
        return pur.id, pinv_id

    db.expire_all()
    bal_initial = db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance
    pur1_id, pinv1_id = _create_purchase_with_paid_invoice("PINV-DEL-1", "del-test-p1")
    db.expire_all()
    assert round(db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance, 2) == round(bal_initial - 400.0, 2)

    # 1. REST DELETE /inventory/raw_materials/{id} cascades invoice, items, payment & restores stock + balance
    del1 = client.delete(f"/inventory/raw_materials/{pur1_id}", headers=headers)
    assert del1.status_code == 200, del1.text
    assert del1.json()["status"] == "deleted"
    db.expire_all()
    assert db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == pur1_id).first() is None
    assert db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == pinv1_id).first() is None
    assert db.query(models.InvoicePayment).filter(models.InvoicePayment.invoice_id == pinv1_id).count() == 0
    assert round(db.query(models.Product).filter(models.Product.id == prod.id).first().stock_primary, 2) == 50.0
    assert round(db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance, 2) == round(bal_initial, 2)

    # 2. Sync delete /sync/delete/raw_material_purchases also cascades dependents cleanly without FK errors
    pur2_id, pinv2_id = _create_purchase_with_paid_invoice("PINV-DEL-2", "del-test-p2")
    del2 = client.post("/sync/delete/raw_material_purchases", headers=headers, json=[{"id": pur2_id}])
    assert del2.status_code == 200, del2.text
    assert del2.json()["deleted"] == 1
    db.expire_all()
    assert db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.id == pinv2_id).first() is None
    assert round(db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance, 2) == round(bal_initial, 2)
