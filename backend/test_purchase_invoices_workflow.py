import json
import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_PURCHASE_INV_DB",
        Path(__file__).parent / ".pytest_purchase_invoices.db",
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
def pur_inv_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.InvoicePayment,
            models.Transaction,
            models.Account,
            models.PurchaseInvoiceItem,
            models.PurchaseInvoice,
            models.RawMaterialPurchase,
            models.Product,
            models.ProductType,
            models.Vendor,
            models.Employee,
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
            organization_id=9701,
            org_name="Purchase Inv Test Org",
            code="PITO",
            is_active=True,
        )
        comp = models.Company(
            id=9801,
            name="Coir Fiber Mill",
            organization_id=9701,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp])
        db.commit()

        r_mgr = models.Role(
            name="Purchase Manager",
            code="PUR_MGR",
            scope="company",
            organization_id=9701,
            company_id=9801,
            status="Active",
            is_active=True,
        )
        r_viewer = models.Role(
            name="Purchase Viewer",
            code="PUR_VIEWER",
            scope="company",
            organization_id=9701,
            company_id=9801,
            status="Active",
            is_active=True,
        )
        db.add_all([r_mgr, r_viewer])
        db.commit()

        _grant_role_permissions(
            db,
            r_mgr.id,
            [
                "purchases.vendors.view",
                "purchases.vendors.create",
                "purchases.orders.view",
                "purchases.orders.create",
                "purchases.orders.edit",
                "purchases.orders.cancel",
                "purchases.payments.disburse",
                "inventory.stock.view",
            ],
        )
        _grant_role_permissions(
            db,
            r_viewer.id,
            [
                "purchases.orders.view",
                "inventory.stock.view",
            ],
        )

        pwd = auth.get_password_hash("TestPass123!")
        u_mgr = models.User(
            id=9851,
            username="pur_inv_mgr",
            hashed_password=pwd,
            role="Manager",
            organization_id=9701,
            company_id=9801,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_viewer = models.User(
            id=9852,
            username="pur_inv_viewer",
            hashed_password=pwd,
            role="Viewer",
            organization_id=9701,
            company_id=9801,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_mgr, u_viewer])
        db.commit()
        db.add_all(
            [
                models.UserRole(user_id=u_mgr.id, role_id=r_mgr.id, organization_id=9701, company_id=9801),
                models.UserRole(user_id=u_viewer.id, role_id=r_viewer.id, organization_id=9701, company_id=9801),
            ]
        )
        db.commit()

        vendor = models.Vendor(
            company_id=9801,
            name="Green Husk Suppliers",
            contact_person="Mani",
            phone="9876543210",
            address="Pollachi Main Rd",
            gstin="33ABCDE1234F1Z5",
            state="Tamil Nadu",
            bank_accounts=json.dumps(
                [{"bank_name": "SBI Pollachi", "ac_no": "1234567890", "ifsc": "SBIN0001234", "ac_type": "Current"}]
            ),
        )
        emp = models.Employee(
            company_id=9801,
            name="Supervisor Ravi",
            designation="Supervisor",
            phone="9000000001",
            wage_type="Monthly",
            wage_rate=15000.0,
        )
        ptype = models.ProductType(company_id=9801, name="Raw Materials")
        db.add_all([vendor, emp, ptype])
        db.commit()
        db.refresh(vendor)
        db.refresh(emp)
        db.refresh(ptype)

        # 1 Load = 1000 KG (conversion_factor = 1000.0)
        prod = models.Product(
            company_id=9801,
            name="Raw Coconut Husk",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit="Load",
            conversion_factor=1000.0,
            opening_stock_primary=500.0,
            stock_primary=500.0,
            gst_rate=5.0,
        )
        db.add(prod)
        db.commit()
        db.refresh(prod)

        mgr_tok = auth.create_access_token(
            {"sub": u_mgr.username, "user_id": u_mgr.id, "company_id": 9801, "organization_id": 9701}
        )
        view_tok = auth.create_access_token(
            {"sub": u_viewer.username, "user_id": u_viewer.id, "company_id": 9801, "organization_id": 9701}
        )
        yield {
            "db": db,
            "vendor_id": vendor.id,
            "emp_id": emp.id,
            "product_id": prod.id,
            "mgr_headers": {"Authorization": f"Bearer {mgr_tok}", "X-Company-Id": "9801"},
            "viewer_headers": {"Authorization": f"Bearer {view_tok}", "X-Company-Id": "9801"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def test_purchase_invoice_split_payments_and_single_stock_increase(pur_inv_env):
    headers = pur_inv_env["mgr_headers"]
    viewer_headers = pur_inv_env["viewer_headers"]
    db = pur_inv_env["db"]
    vendor_id = pur_inv_env["vendor_id"]
    emp_id = pur_inv_env["emp_id"]
    product_id = pur_inv_env["product_id"]

    # 1. Create Raw Material Purchase (2 Loads = 2000 KG @ ₹6000/Load = ₹12000)
    res_pur = client.post(
        "/inventory/raw_materials",
        headers=headers,
        json={
            "product_id": product_id,
            "quantity_primary": 2000.0,
            "quantity_secondary": 2.0,
            "unit_type": "Load",
            "price_per_unit": 6000.0,
            "handled_by_employee_id": emp_id,
            "vendor_id": vendor_id,
            "cost": 12000.0,
        },
    )
    assert res_pur.status_code == 200, res_pur.text
    purchase_id = res_pur.json()["id"]

    # Verify stock increased once: 500 + 2000 = 2500 KG
    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert prod.stock_primary == 2500.0

    # 2. Create 1st Purchase Invoice (Grand Total = 14700, Paid = 5000, Discount = 200 -> Bal = 9500)
    res_inv1 = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": purchase_id,
            "invoice_no": "PINV/2612/0001",
            "invoice_date": "03/12/2026",
            "purchase_date": "03/12/2026",
            "vendor_id": vendor_id,
            "subtotal": 12000.0,
            "loading_charges": 500.0,
            "freight_charges": 1500.0,
            "freight_paid_by": "Buyer",
            "taxable_amount": 14000.0,
            "cgst_amount": 350.0,
            "sgst_amount": 350.0,
            "igst_amount": 0.0,
            "grand_total": 14700.0,
            "previous_paid": 0.0,
            "paid_amount": 5000.0,
            "discount": 200.0,
            "balance_amount": 9500.0,
            "status": "Partial",
            "payment_account": "Petty Cash",
            "payment_method": "Cash",
            "items": [
                {
                    "product_id": product_id,
                    "description": "Raw Coconut Husk",
                    "primary_qty": 2000.0,
                    "secondary_qty": 2.0,
                    "primary_unit": "KG",
                    "secondary_unit": "Load",
                    "conversion_factor": 1000.0,
                    "price_per_primary": 6.0,
                    "price_per_secondary": 6000.0,
                    "gst_rate": 5.0,
                    "amount": 12000.0,
                }
            ],
        },
    )
    assert res_inv1.status_code == 200, res_inv1.text
    inv1_id = res_inv1.json()["id"]

    # Stock MUST remain 2500.0 (no duplicate increase!)
    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    pur = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == purchase_id).first()
    assert prod.stock_primary == 2500.0
    assert pur.paid_amount == 5000.0
    assert pur.discount == 200.0
    assert pur.payment_status == "Partial"

    # 3. Create 2nd split Purchase Invoice (Paid = 4500) -> Cumulative = 9500, Status = Partial
    res_inv2 = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": purchase_id,
            "invoice_no": "PINV/2612/0002",
            "vendor_id": vendor_id,
            "grand_total": 14700.0,
            "previous_paid": 5000.0,
            "paid_amount": 4500.0,
            "discount": 200.0,
            "balance_amount": 5000.0,
            "status": "Partial",
            "payment_account": "Petty Cash",
            "items": [],
        },
    )
    assert res_inv2.status_code == 200, res_inv2.text
    inv2_id = res_inv2.json()["id"]

    db.expire_all()
    pur = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == purchase_id).first()
    assert pur.paid_amount == 9500.0
    assert pur.payment_status == "Partial"

    # 4. Create 3rd split Purchase Invoice (Paid = 5000) -> Cumulative = 14500, Status = Paid
    res_inv3 = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": purchase_id,
            "invoice_no": "PINV/2612/0003",
            "vendor_id": vendor_id,
            "grand_total": 14700.0,
            "previous_paid": 9500.0,
            "paid_amount": 5000.0,
            "discount": 200.0,
            "balance_amount": 0.0,
            "status": "Paid",
            "payment_account": "Petty Cash",
            "items": [],
        },
    )
    assert res_inv3.status_code == 200, res_inv3.text
    inv3_id = res_inv3.json()["id"]

    db.expire_all()
    pur = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == purchase_id).first()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert pur.paid_amount == 14500.0
    assert pur.payment_status == "Paid"
    assert prod.stock_primary == 2500.0

    # 5. Update 2nd invoice and delete 3rd invoice -> status reverts to Partial cleanly & stock unchanged
    res_upd = client.put(
        f"/inventory/purchase-invoices/{inv2_id}",
        headers=headers,
        json={"paid_amount": 4000.0, "balance_amount": 5500.0},
    )
    assert res_upd.status_code == 200, res_upd.text

    res_del3 = client.delete(f"/inventory/purchase-invoices/{inv3_id}", headers=headers)
    assert res_del3.status_code == 200, res_del3.text

    db.expire_all()
    pur = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == purchase_id).first()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert pur.paid_amount == 9000.0  # 5000 + 4000
    assert pur.payment_status == "Partial"
    assert prod.stock_primary == 2500.0

    # 6. Edit Raw Material Purchase updates stock once (2000 -> 2500 => stock 2500 -> 3000)
    res_pur_upd = client.put(
        f"/inventory/raw_materials/{purchase_id}",
        headers=headers,
        json={"quantity_primary": 2500.0, "quantity_secondary": 2.5},
    )
    assert res_pur_upd.status_code == 200, res_pur_upd.text
    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert prod.stock_primary == 3000.0

    # 7. RBAC: Viewer cannot create/delete purchase invoices
    res_forbid = client.post(
        "/inventory/purchase-invoices",
        headers=viewer_headers,
        json={"invoice_no": "PINV/FORBID/1", "grand_total": 100.0, "items": []},
    )
    assert res_forbid.status_code == 403

    # Verify list endpoint and single-get endpoint return active invoices with vendor snapshot
    res_list = client.get("/inventory/purchase-invoices", headers=headers)
    assert res_list.status_code == 200
    ids = [r["id"] for r in res_list.json()]
    assert inv1_id in ids and inv2_id in ids and inv3_id not in ids

    res_single = client.get(f"/inventory/purchase-invoices/{inv1_id}", headers=headers)
    assert res_single.status_code == 200, res_single.text
    assert res_single.json()["vendor_name"] == "Green Husk Suppliers"

    # 8. Idempotency Key: repeated POST with same X-Idempotency-Key returns same invoice without duplicate
    idem_payload = {
        "purchase_id": purchase_id,
        "invoice_no": "PINV/2612/0099",
        "vendor_id": vendor_id,
        "grand_total": 14700.0,
        "previous_paid": 9000.0,
        "paid_amount": 1000.0,
        "discount": 200.0,
        "balance_amount": 4500.0,
        "status": "Partial",
        "payment_account": "Petty Cash",
        "items": [],
    }
    idem_headers = {**headers, "X-Idempotency-Key": "test-pinv-idem-0099"}
    r_idem1 = client.post("/inventory/purchase-invoices", headers=idem_headers, json=idem_payload)
    r_idem2 = client.post("/inventory/purchase-invoices", headers=idem_headers, json=idem_payload)
    assert r_idem1.status_code == 200, r_idem1.text
    assert r_idem2.status_code == 200, r_idem2.text
    assert r_idem1.json()["id"] == r_idem2.json()["id"]
    idem_inv_id = r_idem1.json()["id"]

    # Verify Daily Ledger Transaction created for that payment & account balance updated
    db.expire_all()
    txns = db.query(models.Transaction).filter(
        models.Transaction.source_module == "PURCHASE_INVOICE",
        models.Transaction.source_record_id == idem_inv_id,
    ).all()
    assert len(txns) == 1
    assert txns[0].txn_type == "Debit"
    assert txns[0].amount == pytest.approx(1000.0)

    # 9. Creating invoice on a Verified/Sealed RawMaterialPurchase succeeds cleanly and PUT/DELETE updates Ledger
    from services.governance_guard import governance_registry
    from services.governance_state import VerificationStatus, LockStatus
    governance_registry.set_state(
        "raw_material_purchases",
        purchase_id,
        VerificationStatus.VERIFIED,
        LockStatus.SEALED,
    )
    r_verified = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": purchase_id,
            "invoice_no": "PINV/2612/0100",
            "vendor_id": vendor_id,
            "grand_total": 14700.0,
            "previous_paid": 10000.0,
            "paid_amount": 500.0,
            "discount": 200.0,
            "balance_amount": 4000.0,
            "status": "Partial",
            "payment_account": "Petty Cash",
            "items": [],
        },
    )
    assert r_verified.status_code == 200, r_verified.text
    ver_inv_id = r_verified.json()["id"]
    db.expire_all()
    pur = db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == purchase_id).first()
    assert pur.paid_amount == pytest.approx(10500.0)

    # Deleting that invoice removes its Daily Ledger transaction cleanly
    r_del_ver = client.delete(f"/inventory/purchase-invoices/{ver_inv_id}", headers=headers)
    assert r_del_ver.status_code == 200, r_del_ver.text
    db.expire_all()
    rem_txns = db.query(models.Transaction).filter(
        models.Transaction.source_module == "PURCHASE_INVOICE",
        models.Transaction.source_record_id == ver_inv_id,
    ).all()
    assert len(rem_txns) == 0


def test_unpaid_split_cash_bank_balances_edit_delete_validation_and_isolation(pur_inv_env):
    headers = pur_inv_env["mgr_headers"]
    db = pur_inv_env["db"]
    vendor_id = pur_inv_env["vendor_id"]
    emp_id = pur_inv_env["emp_id"]
    product_id = pur_inv_env["product_id"]

    # Seed isolated Cash & Bank accounts + an unrelated Daily Ledger txn that must never be touched
    cash_acc = models.Account(
        company_id=9801,
        name="Mill Cash Box",
        type="Cash",
        opening_balance=20000.0,
        current_balance=20000.0,
        active=1,
    )
    bank_acc = models.Account(
        company_id=9801,
        name="HDFC Current A/C",
        type="Bank",
        opening_balance=50000.0,
        current_balance=50000.0,
        active=1,
    )
    unrelated_txn = models.Transaction(
        company_id=9801,
        txn_date="2026-12-01",
        txn_type="Credit",
        module="Sales",
        category="Sales",
        payment_account="Mill Cash Box",
        amount=1000.0,
        description="Unrelated Sales Receipt",
        source_module="SALES",
        source_record_id=999,
        source_transaction_type="RECEIPT",
    )
    db.add_all([cash_acc, bank_acc, unrelated_txn])
    db.commit()

    # Recalc initial cash balance with unrelated_txn (20000 + 1000 = 21000)
    from routers.inventory_router import _recalc_account_balance
    _recalc_account_balance(db, 9801, "Mill Cash Box")
    db.commit()
    db.refresh(cash_acc)
    assert cash_acc.current_balance == pytest.approx(21000.0)

    # Create fresh RawMaterialPurchase (₹10,000)
    res_pur = client.post(
        "/inventory/raw_materials",
        headers=headers,
        json={
            "product_id": product_id,
            "quantity_primary": 1000.0,
            "quantity_secondary": 1.0,
            "unit_type": "KG",
            "price_per_unit": 10.0,
            "handled_by_employee_id": emp_id,
            "vendor_id": vendor_id,
            "cost": 10000.0,
        },
    )
    assert res_pur.status_code == 200, res_pur.text
    pur_id = res_pur.json()["id"]

    # 1. Validation failure (paid > 0 without payment_account) leaves NO partial invoice or txn
    bad_pay = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": pur_id,
            "vendor_id": vendor_id,
            "grand_total": 10000.0,
            "paid_amount": 2000.0,
            "payment_account": "",
            "items": [],
        },
    )
    assert bad_pay.status_code == 400
    assert db.query(models.PurchaseInvoice).filter(models.PurchaseInvoice.purchase_id == pur_id).count() == 0

    # 2. Unpaid invoice (paid_amount = 0) creates NO Daily Ledger payment transaction
    r_unpaid = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": pur_id,
            "vendor_id": vendor_id,
            "invoice_date": "03/12/2026",
            "grand_total": 10000.0,
            "paid_amount": 0.0,
            "discount": 0.0,
            "payment_account": "Mill Cash Box",
            "items": [{"product_id": product_id, "description": "Husk", "primary_qty": 1000.0, "price_per_primary": 10.0, "amount": 10000.0}],
        },
    )
    assert r_unpaid.status_code == 200, r_unpaid.text
    unpaid_inv = r_unpaid.json()
    assert unpaid_inv["status"] == "Unpaid"
    assert unpaid_inv["balance_amount"] == pytest.approx(10000.0)
    assert len(unpaid_inv["items"]) == 1
    db.expire_all()
    assert db.query(models.Transaction).filter(models.Transaction.source_module == "PURCHASE_INVOICE", models.Transaction.source_record_id == unpaid_inv["id"]).count() == 0
    assert db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance == pytest.approx(21000.0)

    # 3. Split payment 1 via Cash (₹4,000) -> Cash becomes 21000 - 4000 = 17000
    r_p1 = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": pur_id,
            "vendor_id": vendor_id,
            "invoice_date": "03/12/2026",
            "grand_total": 10000.0,
            "paid_amount": 4000.0,
            "payment_account": "Mill Cash Box",
            "payment_method": "Cash",
            "payment_date": "2026-12-03T10:00:00",
            "items": [{"product_id": product_id, "description": "Husk", "primary_qty": 1000.0, "price_per_primary": 10.0, "amount": 10000.0}],
        },
    )
    assert r_p1.status_code == 200, r_p1.text
    p1 = r_p1.json()
    assert p1["status"] == "Partial"
    assert p1["balance_amount"] == pytest.approx(6000.0)
    db.expire_all()
    assert db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance == pytest.approx(17000.0)

    # 4. Split payment 2 via Bank (₹6,000) -> Bank becomes 50000 - 6000 = 44000, invoice status Paid
    r_p2 = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "purchase_id": pur_id,
            "vendor_id": vendor_id,
            "invoice_date": "04/12/2026",
            "grand_total": 10000.0,
            "paid_amount": 6000.0,
            "payment_account": "HDFC Current A/C",
            "payment_method": "NEFT",
            "payment_date": "2026-12-04T11:00:00",
            "items": [{"product_id": product_id, "description": "Husk", "primary_qty": 1000.0, "price_per_primary": 10.0, "amount": 10000.0}],
        },
    )
    assert r_p2.status_code == 200, r_p2.text
    p2 = r_p2.json()
    assert p2["previous_paid"] == pytest.approx(4000.0)
    assert p2["balance_amount"] == pytest.approx(0.0)
    assert p2["status"] == "Paid"
    db.expire_all()
    assert db.query(models.Account).filter(models.Account.id == bank_acc.id).first().current_balance == pytest.approx(44000.0)

    # 5. Edit p2: change amount to ₹3,000 AND account to Mill Cash Box (without resending items -> items must stay!)
    r_edit = client.put(
        f"/inventory/purchase-invoices/{p2['id']}",
        headers=headers,
        json={
            "paid_amount": 3000.0,
            "payment_account": "Mill Cash Box",
            "payment_method": "Cash",
        },
    )
    assert r_edit.status_code == 200, r_edit.text
    edited = r_edit.json()
    assert len(edited["items"]) == 1  # items preserved!
    assert edited["balance_amount"] == pytest.approx(3000.0)
    assert edited["status"] == "Partial"
    db.expire_all()
    # Bank restored to 50000, Cash is now 21000 - 4000 - 3000 = 14000
    assert db.query(models.Account).filter(models.Account.id == bank_acc.id).first().current_balance == pytest.approx(50000.0)
    assert db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance == pytest.approx(14000.0)
    # Still only 1 txn for p2 (no duplicate)
    p2_txns = db.query(models.Transaction).filter(models.Transaction.source_module == "PURCHASE_INVOICE", models.Transaction.source_record_id == p2["id"]).all()
    assert len(p2_txns) == 1
    assert p2_txns[0].amount == pytest.approx(3000.0)

    # 6. Delete p2: reverses ₹3,000 on Mill Cash Box (14000 -> 17000), preserves unrelated_txn & p1 txn, logs DELETE_REVERSAL audit
    r_del = client.delete(f"/inventory/purchase-invoices/{p2['id']}", headers=headers)
    assert r_del.status_code == 200, r_del.text
    db.expire_all()
    assert db.query(models.Account).filter(models.Account.id == cash_acc.id).first().current_balance == pytest.approx(17000.0)
    assert db.query(models.Transaction).filter(models.Transaction.id == unrelated_txn.id).first() is not None
    assert db.query(models.Transaction).filter(models.Transaction.source_module == "PURCHASE_INVOICE", models.Transaction.source_record_id == p1["id"]).count() == 1
    rev_audit = db.query(models.AuditLog).filter(
        models.AuditLog.entity_type == "transactions",
        models.AuditLog.action == "DELETE_REVERSAL",
    ).first()
    assert rev_audit is not None

    # 7. Cross-company isolation: another organization/company cannot read/edit/delete Company 9801 invoice
    org_b = models.Organization(organization_id=9799, org_name="Other Org", code="OTHO", is_active=True)
    comp_b = models.Company(id=9899, name="Other Mill", organization_id=9799, status="Active", is_active=True)
    role_b = models.Role(name="Other Mgr", code="OT_MGR", scope="company", organization_id=9799, company_id=9899, status="Active", is_active=True)
    u_b = models.User(id=9899, username="other_mgr", hashed_password=auth.get_password_hash("TestPass123!"), role="Manager", organization_id=9799, company_id=9899, is_active=True, status="Active")
    db.add_all([org_b, comp_b, role_b, u_b])
    db.commit()
    _grant_role_permissions(db, role_b.id, ["purchases.orders.view", "purchases.orders.create", "purchases.orders.edit", "purchases.orders.cancel"])
    db.add(models.UserRole(user_id=u_b.id, role_id=role_b.id, organization_id=9799, company_id=9899))
    db.commit()
    invalidate_permissions_cache()
    other_headers = {
        "Authorization": f"Bearer {auth.create_access_token({'sub': u_b.username, 'user_id': u_b.id, 'company_id': 9899, 'organization_id': 9799})}",
        "X-Company-Id": "9899",
    }
    assert client.get(f"/inventory/purchase-invoices/{p1['id']}", headers=other_headers).status_code == 404
    assert client.put(f"/inventory/purchase-invoices/{p1['id']}", json={"remarks": "hack"}, headers=other_headers).status_code == 403
    assert client.delete(f"/inventory/purchase-invoices/{p1['id']}", headers=other_headers).status_code == 403
