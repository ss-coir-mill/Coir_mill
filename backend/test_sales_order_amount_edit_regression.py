import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_SALES_ORDER_AMOUNT_EDIT_DB",
        Path(__file__).parent / ".pytest_sales_order_amount_edit.db",
    )
)
os.environ["DATABASE_URL"] = f"sqlite:///{SCRATCH_DB.as_posix()}"
os.environ["ALLOW_SQLITE"] = "1"
os.environ["ENV"] = "testing"
os.environ["TESTING"] = "1"

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from services.ledger_cascade_service import (
    cascade_delete_from_transaction,
    upsert_linked_ledger_transaction,
)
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
def sales_edit_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.AuditLog,
            models.InvoicePayment,
            models.GstInvoiceItem,
            models.GstInvoice,
            models.Transaction,
            models.Account,
            models.InvoiceItem,
            models.Invoice,
            models.Client,
            models.Product,
            models.ProductType,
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
            organization_id=9851,
            org_name="Sales Order Edit Org",
            code="SOE",
            is_active=True,
        )
        comp = models.Company(
            id=9951,
            name="Sales Order Edit Coir Mill",
            organization_id=9851,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp])
        db.commit()

        role = models.Role(
            name="Sales Order Edit Manager",
            code="SALES_EDIT_MGR",
            scope="company",
            organization_id=9851,
            company_id=9951,
            status="Active",
            is_active=True,
        )
        db.add(role)
        db.commit()

        _grant_role_permissions(
            db,
            role.id,
            [
                "sales.customers.view",
                "sales.customers.create",
                "sales.invoices.view",
                "sales.invoices.create",
                "sales.invoices.edit",
                "sales.invoices.cancel",
                "sales.receipts.collect",
                "inventory.stock.view",
                "ledger.daily.view",
                "ledger.vouchers.view",
                "ledger.vouchers.edit",
                "ledger.accounts.view",
                "ledger.periods.view",
            ],
        )

        pwd = auth.get_password_hash("TestPass123!")
        user = models.User(
            id=9961,
            username="sales_edit_mgr",
            hashed_password=pwd,
            role="Manager",
            organization_id=9851,
            company_id=9951,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add(user)
        db.commit()
        db.add(
            models.UserRole(
                user_id=user.id,
                role_id=role.id,
                organization_id=9851,
                company_id=9951,
            )
        )
        db.commit()

        customer = models.Client(
            company_id=9951,
            company_name="Mohan Coir Buyers",
            contact_person="Mohan",
            phone="9999999999",
            address="Pollachi",
        )
        ptype = models.ProductType(company_id=9951, name="Coir Goods")
        acc_cash = models.Account(
            company_id=9951,
            name="Petty Cash",
            type="Cash",
            opening_balance=1000.0,
            current_balance=1000.0,
        )
        db.add_all([customer, ptype, acc_cash])
        db.commit()
        db.refresh(customer)
        db.refresh(ptype)
        db.refresh(acc_cash)

        prod = models.Product(
            company_id=9951,
            name="Coir Yarn",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit=None,
            conversion_factor=1.0,
            opening_stock_primary=5000.0,
            stock_primary=5000.0,
            auto_convert=False,
        )
        db.add(prod)
        db.commit()
        db.refresh(prod)

        token = auth.create_access_token(
            {
                "sub": user.username,
                "user_id": user.id,
                "company_id": 9951,
                "organization_id": 9851,
            }
        )
        yield {
            "db": db,
            "user_id": user.id,
            "client_id": customer.id,
            "product_id": prod.id,
            "cash_account_id": acc_cash.id,
            "headers": {"Authorization": f"Bearer {token}", "X-Company-Id": "9951"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def _create_sales_order(headers, client_id: int, product_id: int, qty: float, rate: float) -> dict:
    amount = round(qty * rate, 2)
    res = client.post(
        "/sales/invoices",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": amount,
            "items": [
                {
                    "product_id": product_id,
                    "quantity": qty,
                    "unit_type": "KG",
                    "price_per_unit": rate,
                    "amount": amount,
                }
            ],
        },
    )
    assert res.status_code == 200, res.text
    return res.json()


def _edit_sales_order_amount(headers, inv_id: int, client_id: int, product_id: int, qty: float, rate: float) -> dict:
    amount = round(qty * rate, 2)
    res = client.put(
        f"/sales/invoices/{inv_id}",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": amount,
            "date": "2026-12-30T10:00:00",
            "items": [
                {
                    "product_id": product_id,
                    "quantity": qty,
                    "unit_type": "KG",
                    "price_per_unit": rate,
                    "amount": amount,
                }
            ],
        },
    )
    assert res.status_code == 200, res.text
    return res.json()


def test_1_increase_and_reduce_standalone_sales_order_preserves_payments_and_prevents_duplicate_ledger(sales_edit_env):
    headers = sales_edit_env["headers"]
    db = sales_edit_env["db"]
    client_id = sales_edit_env["client_id"]
    product_id = sales_edit_env["product_id"]

    # Create Sales Order for ₹340
    inv = _create_sales_order(headers, client_id, product_id, qty=1.0, rate=340.0)
    inv_id = inv["id"]

    # Record ₹200 payment on the Sales Order (creates 1 SALE_RECEIPT ledger entry)
    res_pay = client.put(
        f"/sales/invoices/{inv_id}",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": 340.0,
            "paid_amount": 200.0,
            "payment_account": "Petty Cash",
            "payment_date": "2026-12-30",
            "items": [
                {
                    "product_id": product_id,
                    "quantity": 1.0,
                    "unit_type": "KG",
                    "price_per_unit": 340.0,
                    "amount": 340.0,
                }
            ],
        },
    )
    assert res_pay.status_code == 200, res_pay.text
    assert res_pay.json()["paid_amount"] == pytest.approx(200.0)
    assert res_pay.json()["payment_status"] == "Partial"

    db.expire_all()
    txns_before = (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == inv_id)
        .all()
    )
    assert len(txns_before) == 1
    assert txns_before[0].amount == pytest.approx(200.0)
    cash_bal_before = db.query(models.Account).filter(models.Account.id == sales_edit_env["cash_account_id"]).first().current_balance

    # Issue A: Edit Sales Order increasing total from ₹340 -> ₹350 (no payment fields sent)
    upd_up = _edit_sales_order_amount(headers, inv_id, client_id, product_id, qty=1.0, rate=350.0)
    assert upd_up["total_amount"] == pytest.approx(350.0)
    assert upd_up["paid_amount"] == pytest.approx(200.0)
    assert upd_up["payment_status"] == "Partial"
    assert round(upd_up["total_amount"] - upd_up["paid_amount"], 2) == pytest.approx(150.0)

    # Issue B: Reduce total from ₹350 -> ₹340 and repeat identical save -> ZERO duplicate ledger entries
    upd_down = _edit_sales_order_amount(headers, inv_id, client_id, product_id, qty=1.0, rate=340.0)
    assert upd_down["total_amount"] == pytest.approx(340.0)
    assert upd_down["paid_amount"] == pytest.approx(200.0)
    assert upd_down["payment_status"] == "Partial"

    upd_repeat = _edit_sales_order_amount(headers, inv_id, client_id, product_id, qty=1.0, rate=340.0)
    assert upd_repeat["paid_amount"] == pytest.approx(200.0)

    db.expire_all()
    txns_after = (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == inv_id)
        .all()
    )
    assert len(txns_after) == 1
    assert txns_after[0].id == txns_before[0].id
    assert txns_after[0].amount == pytest.approx(200.0)
    cash_bal_after = db.query(models.Account).filter(models.Account.id == sales_edit_env["cash_account_id"]).first().current_balance
    assert cash_bal_after == pytest.approx(cash_bal_before)


def test_2_edit_unpaid_fully_paid_and_overpaid_sales_order(sales_edit_env):
    headers = sales_edit_env["headers"]
    db = sales_edit_env["db"]
    client_id = sales_edit_env["client_id"]
    product_id = sales_edit_env["product_id"]

    # Scenario 3: Edit with no payments (paid = 0) -> stays Unpaid, 0 ledger entries
    inv_unpaid = _create_sales_order(headers, client_id, product_id, qty=2.0, rate=100.0)
    upd_unpaid = _edit_sales_order_amount(headers, inv_unpaid["id"], client_id, product_id, qty=3.0, rate=100.0)
    assert upd_unpaid["total_amount"] == pytest.approx(300.0)
    assert float(upd_unpaid.get("paid_amount") or 0.0) == pytest.approx(0.0)
    assert upd_unpaid["payment_status"] == "Unpaid"
    db.expire_all()
    assert (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == inv_unpaid["id"])
        .count()
        == 0
    )

    # Scenario 5 & 6: Fully paid ₹350 -> increase to ₹400 (Partial) -> reduce to ₹300 (Overpaid) -> back to ₹350 (Paid)
    inv_full = _create_sales_order(headers, client_id, product_id, qty=1.0, rate=350.0)
    fid = inv_full["id"]
    # Simulate a pre-existing mobile/offline SALES_ORDER_PAYMENT row
    upsert_linked_ledger_transaction(
        db,
        9951,
        source_module="SALES",
        source_record_id=fid,
        module="Sales",
        related_record_id=fid,
        source_section="NEW_SALES_ORDER",
        source_txn_type="SALES_ORDER_PAYMENT",
        txn_type="Credit",
        txn_date="2026-12-30",
        category="Invoice Payment",
        amount=350.0,
        payment_account="Petty Cash",
        description=f"Sales Invoice - Client ID: {client_id}",
    )
    inv_row = db.query(models.Invoice).filter(models.Invoice.id == fid).first()
    inv_row.paid_amount = 350.0
    inv_row.payment_status = "Paid"
    inv_row.payment_account = "Petty Cash"
    db.commit()

    # Increase to ₹400 -> Paid stays ₹350, Status becomes Partial, Outstanding ₹50
    upd_inc = _edit_sales_order_amount(headers, fid, client_id, product_id, qty=1.0, rate=400.0)
    assert upd_inc["paid_amount"] == pytest.approx(350.0)
    assert upd_inc["payment_status"] == "Partial"

    # Reduce to ₹300 -> Paid stays ₹350, Status becomes Overpaid
    upd_over = _edit_sales_order_amount(headers, fid, client_id, product_id, qty=1.0, rate=300.0)
    assert upd_over["paid_amount"] == pytest.approx(350.0)
    assert upd_over["payment_status"] == "Overpaid"

    # Also test calling upsert_linked_ledger_transaction with SALE_RECEIPT when SALES_ORDER_PAYMENT exists: updates in-place, never duplicates!
    upsert_linked_ledger_transaction(
        db,
        9951,
        source_module="SALES",
        source_record_id=fid,
        module="Sales",
        related_record_id=fid,
        source_section="NEW_SALE",
        source_txn_type="SALE_RECEIPT",
        txn_type="Credit",
        txn_date="2026-12-30",
        category="Sale Payment",
        amount=350.0,
        payment_account="Petty Cash",
        description=f"Sales Invoice #{fid} Receipt",
    )
    db.commit()
    db.expire_all()
    assert (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == fid)
        .count()
        == 1
    )


def test_3_linked_gst_invoice_sales_order_edit_and_cascade_protection(sales_edit_env):
    headers = sales_edit_env["headers"]
    db = sales_edit_env["db"]
    client_id = sales_edit_env["client_id"]
    product_id = sales_edit_env["product_id"]

    # Scenario 7 (exact production case): Sales Order -> Linked GST Invoice -> GST Invoice Payment -> Edit Sales Order
    sale = _create_sales_order(headers, client_id, product_id, qty=48.0, rate=340.0)
    sale_id = sale["id"]

    gst_cust = models.GstCustomer(
        company_id=9951,
        name_board="Mohan Coir Buyers",
        contact_person="Mohan",
        phone="9999999999",
        address="Pollachi",
        state="Tamil Nadu",
    )
    db.add(gst_cust)
    db.commit()
    db.refresh(gst_cust)

    gi = models.GstInvoice(
        company_id=9951,
        sale_id=sale_id,
        invoice_no="INV/2612/9001",
        date="2026-12-26",
        customer_id=gst_cust.id,
        subtotal=16320.0,
        taxable_amount=16320.0,
        cgst_amount=0.0,
        sgst_amount=0.0,
        igst_amount=0.0,
        round_off=0.0,
        grand_total=16320.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=16320.0,
        status="Unpaid",
    )
    db.add(gi)
    db.commit()
    db.refresh(gi)
    gi_id = gi.id

    res_gpay = client.post(
        f"/sales/gst-invoices/{gi_id}/payments",
        headers=headers,
        json={
            "paid_amount": 15000.0,
            "discount": 0.0,
            "payment_date": "2026-12-30",
            "payment_account": "Petty Cash",
            "notes": "Advance receipt",
        },
    )
    assert res_gpay.status_code == 200, res_gpay.text
    assert res_gpay.json()["payment"]["amount"] == pytest.approx(15000.0)

    db.expire_all()
    cash_after_pay = db.query(models.Account).filter(models.Account.id == sales_edit_env["cash_account_id"]).first().current_balance
    gst_txns = (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "GST_INVOICE", models.Transaction.source_record_id == gi_id)
        .all()
    )
    assert len(gst_txns) == 1

    # Edit linked Sales Order amount up (₹340 -> ₹350) -> linked GST Invoice MUST sync grand_total & balance_amount,
    # preserve ₹15,000 paid_amount & InvoicePayment, and create ZERO SALES_RECEIPT duplicates
    upd_gi_sale_up = _edit_sales_order_amount(headers, sale_id, client_id, product_id, qty=48.0, rate=350.0)
    assert upd_gi_sale_up["total_amount"] == pytest.approx(16800.0)
    assert upd_gi_sale_up["paid_amount"] == pytest.approx(15000.0)
    assert upd_gi_sale_up["payment_status"] == "Partial"
    gi_after_up = client.get(f"/sales/gst-invoices/{gi_id}", headers=headers)
    assert gi_after_up.status_code == 200, gi_after_up.text
    gi_up_json = gi_after_up.json()
    assert gi_up_json["grand_total"] == pytest.approx(16800.0)
    assert gi_up_json["paid_amount"] == pytest.approx(15000.0)
    assert gi_up_json["balance_amount"] == pytest.approx(1800.0)
    assert gi_up_json["status"] == "Partial"
    assert len(gi_up_json["items"]) == 1
    assert gi_up_json["items"][0]["rate"] == pytest.approx(350.0)
    assert gi_up_json["items"][0]["amount"] == pytest.approx(16800.0)

    # Edit linked Sales Order amount down (₹350 -> ₹340) -> linked GST Invoice MUST sync back down cleanly
    upd_gi_sale_down = _edit_sales_order_amount(headers, sale_id, client_id, product_id, qty=48.0, rate=340.0)
    assert upd_gi_sale_down["total_amount"] == pytest.approx(16320.0)
    assert upd_gi_sale_down["paid_amount"] == pytest.approx(15000.0)
    assert upd_gi_sale_down["payment_status"] == "Partial"
    gi_after_down = client.get(f"/sales/gst-invoices/{gi_id}", headers=headers)
    assert gi_after_down.status_code == 200
    gi_down_json = gi_after_down.json()
    assert gi_down_json["grand_total"] == pytest.approx(16320.0)
    assert gi_down_json["paid_amount"] == pytest.approx(15000.0)
    assert gi_down_json["balance_amount"] == pytest.approx(1320.0)
    assert gi_down_json["status"] == "Partial"

    db.expire_all()
    sales_dups = (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == sale_id)
        .all()
    )
    assert len(sales_dups) == 0
    assert (
        db.query(models.Account).filter(models.Account.id == sales_edit_env["cash_account_id"]).first().current_balance
        == pytest.approx(cash_after_pay)
    )

    # Cascade protection: even if a legacy stray SALES transaction existed and is deleted,
    # deleting it must re-sync from linked GST Invoice and NOT zero out invoices.paid_amount!
    stray = models.Transaction(
        company_id=9951,
        offline_id=f"STRAY_SALES_{sale_id}",
        txn_date="2026-12-30",
        txn_type="Credit",
        module="Sales",
        category="Sale Payment",
        amount=15000.0,
        payment_account="Petty Cash",
        related_record_id=sale_id,
        source_module="SALES",
        source_record_id=sale_id,
        source_transaction_type="SALE_RECEIPT",
        description="Stray duplicate",
    )
    db.add(stray)
    db.commit()
    db.refresh(stray)

    cascade_delete_from_transaction(db, stray, 9951)
    db.delete(stray)
    db.commit()

    db.expire_all()
    sale_after_cascade = db.query(models.Invoice).filter(models.Invoice.id == sale_id).first()
    assert sale_after_cascade.paid_amount == pytest.approx(15000.0)
    assert sale_after_cascade.payment_status == "Partial"


def test_4_atomic_rollback_on_audit_failure(sales_edit_env, monkeypatch):
    headers = sales_edit_env["headers"]
    db = sales_edit_env["db"]
    client_id = sales_edit_env["client_id"]
    product_id = sales_edit_env["product_id"]

    sale = _create_sales_order(headers, client_id, product_id, qty=1.0, rate=500.0)
    sale_id = sale["id"]

    res_pay = client.put(
        f"/sales/invoices/{sale_id}",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": 500.0,
            "paid_amount": 250.0,
            "payment_account": "Petty Cash",
            "payment_date": "2026-12-30",
            "items": [
                {
                    "product_id": product_id,
                    "quantity": 1.0,
                    "unit_type": "KG",
                    "price_per_unit": 500.0,
                    "amount": 500.0,
                }
            ],
        },
    )
    assert res_pay.status_code == 200, res_pay.text

    from services import governance_guard

    def _boom(*args, **kwargs):
        raise RuntimeError("Simulated mid-transaction failure")

    monkeypatch.setattr(governance_guard.GovernanceAuditHook, "record_audit", _boom)

    with pytest.raises(RuntimeError, match="Simulated mid-transaction failure"):
        client.put(
            f"/sales/invoices/{sale_id}",
            headers=headers,
            json={
                "client_id": client_id,
                "total_amount": 900.0,
                "items": [
                    {
                        "product_id": product_id,
                        "quantity": 1.0,
                        "unit_type": "KG",
                        "price_per_unit": 900.0,
                        "amount": 900.0,
                    }
                ],
            },
        )

    db.expire_all()
    inv_after = db.query(models.Invoice).filter(models.Invoice.id == sale_id).first()
    assert inv_after.total_amount == pytest.approx(500.0)
    assert inv_after.paid_amount == pytest.approx(250.0)
    assert inv_after.payment_status == "Partial"
    assert (
        db.query(models.Transaction)
        .filter(models.Transaction.source_module == "SALES", models.Transaction.source_record_id == sale_id)
        .count()
        == 1
    )


def test_5_sales_order_edit_syncs_gst_taxes_unpaid_fully_paid_items_and_overpayment_guard(sales_edit_env):
    headers = sales_edit_env["headers"]
    db = sales_edit_env["db"]
    client_id = sales_edit_env["client_id"]
    product_id = sales_edit_env["product_id"]

    # Add a second product with HSN & GST rate to verify item addition/editing propagation
    ptype = db.query(models.ProductType).filter(models.ProductType.company_id == 9951).first()
    prod2 = models.Product(
        company_id=9951,
        name="Coir Mat",
        type_id=ptype.id,
        primary_unit="KG",
        hsn_code="5702",
        gst_rate=5.0,
        opening_stock_primary=1000.0,
        stock_primary=1000.0,
        auto_convert=False,
    )
    gst_cust = db.query(models.GstCustomer).filter(models.GstCustomer.company_id == 9951).first()
    db.add(prod2)
    db.commit()
    db.refresh(prod2)

    # A) Unpaid Sales Order -> Unpaid GST Invoice with 5% CGST/SGST -> Edit items & qty/rate
    so_unpaid = _create_sales_order(headers, client_id, product_id, qty=10.0, rate=100.0)
    gi_unpaid = models.GstInvoice(
        company_id=9951,
        sale_id=so_unpaid["id"],
        invoice_no="INV/2612/9010",
        date="26/12/2026",
        customer_id=gst_cust.id,
        gst_rate=5.0,
        is_inter_state=0,
        subtotal=1000.0,
        taxable_amount=1000.0,
        cgst_amount=25.0,
        sgst_amount=25.0,
        igst_amount=0.0,
        round_off=0.0,
        grand_total=1050.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=1050.0,
        status="Unpaid",
    )
    db.add(gi_unpaid)
    db.commit()
    db.refresh(gi_unpaid)
    db.add(
        models.GstInvoiceItem(
            company_id=9951,
            invoice_id=gi_unpaid.id,
            s_no=1,
            description="Coir Yarn",
            hsn="5305",
            qty=10.0,
            rate=100.0,
            amount=1000.0,
            unit="KG",
            taxable_amount=1000.0,
            cgst_rate=2.5,
            sgst_rate=2.5,
            cgst_amount=25.0,
            sgst_amount=25.0,
            item_total=1050.0,
        )
    )
    db.commit()

    # Edit order items: increase Coir Yarn to 10 * ₹150 = ₹1,500 + add Coir Mat 5 * ₹100 = ₹500
    res_edit_items = client.put(
        f"/sales/invoices/{so_unpaid['id']}",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": 2000.0,
            "items": [
                {"product_id": product_id, "quantity": 10.0, "unit_type": "KG", "price_per_unit": 150.0, "amount": 1500.0},
                {"product_id": prod2.id, "quantity": 5.0, "unit_type": "KG", "price_per_unit": 100.0, "amount": 500.0},
            ],
        },
    )
    assert res_edit_items.status_code == 200, res_edit_items.text

    gi_chk = client.get(f"/sales/gst-invoices/{gi_unpaid.id}", headers=headers).json()
    assert gi_chk["invoice_no"] == "INV/2612/9010"
    assert gi_chk["subtotal"] == pytest.approx(2000.0)
    assert gi_chk["cgst_amount"] == pytest.approx(50.0)
    assert gi_chk["sgst_amount"] == pytest.approx(50.0)
    assert gi_chk["grand_total"] == pytest.approx(2100.0)
    assert gi_chk["balance_amount"] == pytest.approx(2100.0)
    assert gi_chk["status"] == "Unpaid"
    assert len(gi_chk["items"]) == 2
    assert gi_chk["items"][0]["hsn"] == "5305"
    assert gi_chk["items"][1]["hsn"] == "5702"

    # B) Full payment on linked GST Invoice (₹340) -> Edit order UP to ₹350 -> Paid preserved, Status=Partial, Balance=₹10
    so_full = _create_sales_order(headers, client_id, product_id, qty=1.0, rate=340.0)
    gi_full = models.GstInvoice(
        company_id=9951,
        sale_id=so_full["id"],
        invoice_no="INV/2612/9011",
        date="26/12/2026",
        customer_id=gst_cust.id,
        gst_rate=0.0,
        subtotal=340.0,
        taxable_amount=340.0,
        cgst_amount=0.0,
        sgst_amount=0.0,
        igst_amount=0.0,
        round_off=0.0,
        grand_total=340.0,
        paid_amount=0.0,
        discount=0.0,
        balance_amount=340.0,
        status="Unpaid",
    )
    db.add(gi_full)
    db.commit()
    db.refresh(gi_full)
    res_fp = client.post(
        f"/sales/gst-invoices/{gi_full.id}/payments",
        headers=headers,
        json={"paid_amount": 340.0, "payment_date": "2026-12-30", "payment_account": "Petty Cash"},
    )
    assert res_fp.status_code == 200, res_fp.text

    # Edit order UP to ₹350
    res_up = _edit_sales_order_amount(headers, so_full["id"], client_id, product_id, qty=1.0, rate=350.0)
    assert res_up["paid_amount"] == pytest.approx(340.0)
    assert res_up["payment_status"] == "Partial"
    gi_full_up = client.get(f"/sales/gst-invoices/{gi_full.id}", headers=headers).json()
    assert gi_full_up["grand_total"] == pytest.approx(350.0)
    assert gi_full_up["paid_amount"] == pytest.approx(340.0)
    assert gi_full_up["balance_amount"] == pytest.approx(10.0)
    assert gi_full_up["status"] == "Partial"

    # Attempt to reduce below settled InvoicePayment history (₹300 < ₹340) -> blocked & rolled back atomically!
    res_too_low = client.put(
        f"/sales/invoices/{so_full['id']}",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": 300.0,
            "items": [{"product_id": product_id, "quantity": 1.0, "unit_type": "KG", "price_per_unit": 300.0, "amount": 300.0}],
        },
    )
    assert res_too_low.status_code == 400
    assert "settled payment history" in res_too_low.text.lower()
    db.expire_all()
    assert db.query(models.Invoice).filter(models.Invoice.id == so_full["id"]).first().total_amount == pytest.approx(350.0)
    assert db.query(models.GstInvoice).filter(models.GstInvoice.id == gi_full.id).first().grand_total == pytest.approx(350.0)

    # C) Legacy paid GST invoice (paid_amount = 350 with NO InvoicePayment rows) reduced to ₹300 -> preserves ₹350 & sets Overpaid
    so_leg = _create_sales_order(headers, client_id, product_id, qty=1.0, rate=350.0)
    gi_leg = models.GstInvoice(
        company_id=9951,
        sale_id=so_leg["id"],
        invoice_no="INV/2612/9012",
        date="26/12/2026",
        customer_id=gst_cust.id,
        gst_rate=0.0,
        subtotal=350.0,
        taxable_amount=350.0,
        cgst_amount=0.0,
        sgst_amount=0.0,
        igst_amount=0.0,
        round_off=0.0,
        grand_total=350.0,
        paid_amount=350.0,
        discount=0.0,
        balance_amount=0.0,
        status="Paid",
    )
    db.add(gi_leg)
    db.commit()
    db.refresh(gi_leg)
    res_leg_down = _edit_sales_order_amount(headers, so_leg["id"], client_id, product_id, qty=1.0, rate=300.0)
    assert res_leg_down["paid_amount"] == pytest.approx(350.0)
    assert res_leg_down["payment_status"] == "Overpaid"
    gi_leg_after = client.get(f"/sales/gst-invoices/{gi_leg.id}", headers=headers).json()
    assert gi_leg_after["grand_total"] == pytest.approx(300.0)
    assert gi_leg_after["paid_amount"] == pytest.approx(350.0)
    assert gi_leg_after["balance_amount"] == pytest.approx(0.0)
    assert gi_leg_after["status"] == "Overpaid"

    # Confirm no duplicate GstInvoices exist for any of those orders
    assert db.query(models.GstInvoice).filter(models.GstInvoice.sale_id == so_unpaid["id"]).count() == 1
    assert db.query(models.GstInvoice).filter(models.GstInvoice.sale_id == so_full["id"]).count() == 1


def test_6_daily_ledger_balance_before_transaction_deterministic(sales_edit_env):
    headers = sales_edit_env["headers"]
    db = sales_edit_env["db"]

    # Create a dedicated isolated Cash account with opening_balance = ₹5,000
    acc = models.Account(
        company_id=9951,
        name="Ledger Walk Cash",
        type="Cash",
        opening_balance=5000.0,
        current_balance=5660.0,
    )
    db.add(acc)
    db.commit()
    db.refresh(acc)

    # Sequence of transactions:
    # 1. t1 on 2026-12-20 Debit 350 -> Before: 5000, After: 4650
    # 2. t2 on 2026-12-20 Credit 500 (same date as t1!) -> Before: 4650, After: 5150
    # 3. t3 on 2026-12-22 Debit 200 -> Before: 5150, After: 4950
    # 4. t4 on 2026-12-25 Credit 710 -> Before: 4950, After: 5660 (latest)
    t1 = models.Transaction(
        company_id=9951,
        txn_date="2026-12-20",
        txn_type="Debit",
        module="General",
        category="Office Expense",
        amount=350.0,
        payment_account="Ledger Walk Cash",
        created_at="2026-12-20T09:00:00",
    )
    t2 = models.Transaction(
        company_id=9951,
        txn_date="2026-12-20",
        txn_type="Credit",
        module="General",
        category="Misc Income",
        amount=500.0,
        payment_account="Ledger Walk Cash",
        created_at="2026-12-20T14:00:00",
    )
    t3 = models.Transaction(
        company_id=9951,
        txn_date="2026-12-22",
        txn_type="Debit",
        module="General",
        category="Office Expense",
        amount=200.0,
        payment_account="Ledger Walk Cash",
        created_at="2026-12-22T10:00:00",
    )
    t4 = models.Transaction(
        company_id=9951,
        txn_date="2026-12-25",
        txn_type="Credit",
        module="General",
        category="Misc Income",
        amount=710.0,
        payment_account="Ledger Walk Cash",
        created_at="2026-12-25T11:00:00",
    )
    db.add_all([t1, t2, t3, t4])
    db.commit()
    for tx in (t1, t2, t3, t4):
        db.refresh(tx)

    # Check old txn t1 (Debit 350): must show Balance Before = 5000.0 (NOT current_balance 5660.0!)
    r1 = client.get(
        "/ledger/balance-before",
        headers=headers,
        params={"account_id": acc.id, "txn_date": "2026-12-20", "exclude_txn_id": t1.id},
    )
    assert r1.status_code == 200, r1.text
    assert r1.json()["balance_before"] == pytest.approx(5000.0)

    # Check same-date later txn t2: must include t1 -> Balance Before = 4650.0
    r2 = client.get(
        "/ledger/balance-before",
        headers=headers,
        params={"account_id": acc.id, "txn_date": "2026-12-20", "exclude_txn_id": t2.id},
    )
    assert r2.status_code == 200
    assert r2.json()["balance_before"] == pytest.approx(4650.0)

    # Check middle txn t3: must show Balance Before = 5150.0
    r3 = client.get(
        "/ledger/balance-before",
        headers=headers,
        params={"account_id": acc.id, "txn_date": "2026-12-22", "exclude_txn_id": t3.id},
    )
    assert r3.status_code == 200
    assert r3.json()["balance_before"] == pytest.approx(5150.0)

    # Check latest txn t4: must show Balance Before = 4950.0 (NOT 5660.0!)
    r4 = client.get(
        "/ledger/balance-before",
        headers=headers,
        params={"account_id": acc.id, "txn_date": "2026-12-25", "exclude_txn_id": t4.id},
    )
    assert r4.status_code == 200
    assert r4.json()["balance_before"] == pytest.approx(4950.0)

    # Verify stored account current_balance was NOT altered merely by querying balance-before
    db.expire_all()
    assert db.query(models.Account).filter(models.Account.id == acc.id).first().current_balance == pytest.approx(5660.0)

    # Verify GET /financial-periods/daily-ledger also exposes balance_before & balance_after per row
    dl_resp = client.get(
        "/financial-periods/daily-ledger",
        headers=headers,
        params={"payment_account": "Ledger Walk Cash", "from_date": "2026-12-01", "to_date": "2026-12-31"},
    )
    assert dl_resp.status_code == 200, dl_resp.text
    by_id = {row["id"]: row for row in dl_resp.json()["transactions"]}
    assert by_id[t1.id]["balance_before"] == pytest.approx(5000.0)
    assert by_id[t1.id]["balance_after"] == pytest.approx(4650.0)
    assert by_id[t2.id]["balance_before"] == pytest.approx(4650.0)
    assert by_id[t2.id]["balance_after"] == pytest.approx(5150.0)
    assert by_id[t4.id]["balance_before"] == pytest.approx(4950.0)
    assert by_id[t4.id]["balance_after"] == pytest.approx(5660.0)
