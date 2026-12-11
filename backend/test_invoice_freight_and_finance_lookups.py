import json
import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_FREIGHT_LOOKUP_DB",
        Path(__file__).parent / ".pytest_freight_lookup.db",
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
def freight_lookup_env():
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
            models.AppConfiguration,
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
            organization_id=9501,
            org_name="Freight Test Org",
            code="FTO",
            is_active=True,
        )
        comp1 = models.Company(
            id=9601,
            name="Buyer Mill A",
            address="100 Pollachi Main",
            gst="33BUYERA1234K1Z1",
            phone="9000111222",
            organization_id=9501,
            status="Active",
            is_active=True,
        )
        comp2 = models.Company(
            id=9602,
            name="Other Company B",
            address="200 Kangayam Rd",
            gst="33OTHERB1234K1Z2",
            organization_id=9501,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp1, comp2])
        db.commit()

        r_admin = models.Role(
            name="Admin",
            code="FT_ADMIN",
            scope="company",
            organization_id=9501,
            company_id=9601,
            status="Active",
            is_active=True,
        )
        r_view = models.Role(
            name="ReadOnly",
            code="FT_VIEW",
            scope="company",
            organization_id=9501,
            company_id=9601,
            status="Active",
            is_active=True,
        )
        db.add_all([r_admin, r_view])
        db.commit()

        _grant_perms(
            db,
            r_admin.id,
            [
                "purchases.orders.view",
                "purchases.orders.create",
                "purchases.orders.edit",
                "purchases.payments.disburse",
                "lookup.payment_mode.view",
                "lookup.payment_mode.create",
                "lookup.payment_mode.edit",
                "lookup.payment_mode.delete",
                "lookup.payment_account_type.view",
                "lookup.payment_account_type.create",
                "lookup.payment_account_type.edit",
            ],
        )
        _grant_perms(db, r_view.id, ["purchases.orders.view", "lookup.payment_mode.view"])

        pwd = auth.get_password_hash("TestPass123!")
        u_admin = models.User(
            id=9651,
            username="ft_admin",
            hashed_password=pwd,
            role="Admin",
            organization_id=9501,
            company_id=9601,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_ro = models.User(
            id=9652,
            username="ft_readonly",
            hashed_password=pwd,
            role="ReadOnly",
            organization_id=9501,
            company_id=9601,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_admin, u_ro])
        db.commit()
        db.add_all(
            [
                models.UserRole(user_id=u_admin.id, role_id=r_admin.id, organization_id=9501, company_id=9601),
                models.UserRole(user_id=u_ro.id, role_id=r_view.id, organization_id=9501, company_id=9601),
            ]
        )
        db.commit()

        vendor = models.Vendor(
            company_id=9601,
            name="Kerala Farms",
            address="Palakkad Road",
            state="Kerala",
            gstin="32VEND1111A1Z1",
            phone="9988776655",
        )
        ptype = models.ProductType(company_id=9601, name="Raw Fiber")
        db.add_all([vendor, ptype])
        db.commit()
        db.refresh(vendor)
        db.refresh(ptype)

        prod = models.Product(
            company_id=9601,
            name="Brown Husk",
            type_id=ptype.id,
            primary_unit="KG",
            stock_primary=100.0,
        )
        db.add(prod)
        db.commit()
        db.refresh(prod)

        tok_admin = auth.create_access_token(
            {"sub": u_admin.username, "user_id": u_admin.id, "company_id": 9601, "organization_id": 9501}
        )
        tok_ro = auth.create_access_token(
            {"sub": u_ro.username, "user_id": u_ro.id, "company_id": 9601, "organization_id": 9501}
        )
        yield {
            "db": db,
            "vendor_id": vendor.id,
            "product_id": prod.id,
            "admin_headers": {"Authorization": f"Bearer {tok_admin}", "X-Company-Id": "9601"},
            "admin_c2_headers": {"Authorization": f"Bearer {tok_admin}", "X-Company-Id": "9602"},
            "ro_headers": {"Authorization": f"Bearer {tok_ro}", "X-Company-Id": "9601"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def test_purchase_invoice_none_zeroes_charges_and_preserves_buyer_delivery(freight_lookup_env):
    headers = freight_lookup_env["admin_headers"]
    db = freight_lookup_env["db"]

    res = client.post(
        "/inventory/purchase-invoices",
        headers=headers,
        json={
            "invoice_no": "PINV/FT/0001",
            "invoice_date": "11/12/2026",
            "vendor_id": freight_lookup_env["vendor_id"],
            "same_as_vendor": 0,
            "delivery_name": "Buyer Mill A",
            "delivery_address": "100 Pollachi Main",
            "delivery_state": "Tamil Nadu",
            "delivery_phone": "9000111222",
            "freight_paid_by": "None",
            "loading_charges": 250.0,
            "freight_charges": 750.0,
            "subtotal": 5000.0,
            "taxable_amount": 5000.0,
            "grand_total": 5000.0,
            "paid_amount": 0.0,
            "items": [
                {
                    "product_id": freight_lookup_env["product_id"],
                    "description": "Brown Husk",
                    "primary_qty": 500.0,
                    "primary_unit": "KG",
                    "price_per_primary": 10.0,
                    "amount": 5000.0,
                }
            ],
        },
    )
    assert res.status_code == 200, res.text
    inv = res.json()
    assert inv["freight_paid_by"] == "None"
    assert inv["loading_charges"] == 0.0
    assert inv["freight_charges"] == 0.0
    assert inv["delivery_name"] == "Buyer Mill A"
    assert inv["delivery_address"] == "100 Pollachi Main"
    assert inv["vendor"]["name"] == "Kerala Farms"

    # Stock untouched (must stay 100.0)
    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == freight_lookup_env["product_id"]).first()
    assert prod.stock_primary == 100.0

    # Switch to Seller then back to None via PUT -> zeroes hidden charges cleanly
    up1 = client.put(
        f"/inventory/purchase-invoices/{inv['id']}",
        headers=headers,
        json={"freight_paid_by": "Seller", "loading_charges": 100.0, "freight_charges": 400.0, "grand_total": 4500.0},
    )
    assert up1.status_code == 200, up1.text
    assert up1.json()["freight_paid_by"] == "Seller"
    assert up1.json()["loading_charges"] == 100.0

    up2 = client.put(
        f"/inventory/purchase-invoices/{inv['id']}",
        headers=headers,
        json={"freight_paid_by": "None", "loading_charges": 100.0, "freight_charges": 400.0, "grand_total": 5000.0},
    )
    assert up2.status_code == 200, up2.text
    assert up2.json()["freight_paid_by"] == "None"
    assert up2.json()["loading_charges"] == 0.0
    assert up2.json()["freight_charges"] == 0.0


def test_config_payment_mode_and_account_type_lookups_rbac_and_extra_data(freight_lookup_env):
    headers = freight_lookup_env["admin_headers"]
    ro_headers = freight_lookup_env["ro_headers"]

    # Auto-seeding for Payment Account Type
    types_res = client.get("/config/items?category=Payment+Account+Type", headers=headers)
    assert types_res.status_code == 200
    type_names = [t["name"] for t in types_res.json()]
    assert "Cash" in type_names
    assert "Bank Account" in type_names

    # Add custom Payment Mode with extra_data
    extra = json.dumps({"mode_type": "UPI", "upi_id": "mill@okicici", "req_ref": True})
    add_res = client.post(
        "/config/items",
        headers=headers,
        json={
            "category": "Payment Mode",
            "name": "GPay Merchant",
            "scope": "company",
            "status": "Active",
            "sort_order": 15,
            "extra_data": extra,
        },
    )
    assert add_res.status_code == 200, add_res.text
    created = add_res.json()
    assert json.loads(created["extra_data"])["upi_id"] == "mill@okicici"

    # Duplicate check (case-insensitive)
    dup_res = client.post(
        "/config/items",
        headers=headers,
        json={"category": "Payment Mode", "name": "gpay merchant", "scope": "company"},
    )
    assert dup_res.status_code == 400

    # Blank name rejected
    blank_res = client.post(
        "/config/items",
        headers=headers,
        json={"category": "Payment Mode", "name": "   ", "scope": "company"},
    )
    assert blank_res.status_code == 400

    # ReadOnly user forbidden from creating or editing lookup
    ro_create = client.post(
        "/config/items",
        headers=ro_headers,
        json={"category": "Payment Mode", "name": "Blocked Mode", "scope": "company"},
    )
    assert ro_create.status_code == 403

    # Update & reload preserves extra_data
    upd_extra = json.dumps({"mode_type": "Cheque", "cheque_type": "PDC", "clearing_days": 3})
    upd_res = client.put(
        f"/config/items/{created['id']}",
        headers=headers,
        json={"extra_data": upd_extra},
    )
    assert upd_res.status_code == 200
    assert json.loads(upd_res.json()["extra_data"])["clearing_days"] == 3

    # Clean up created item
    del_res = client.delete(f"/config/items/{created['id']}", headers=headers)
    assert del_res.status_code == 200
