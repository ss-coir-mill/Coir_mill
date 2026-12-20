import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_SALES_DUAL_UNIT_DB",
        Path(__file__).parent / ".pytest_sales_dual_unit.db",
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
def sales_dual_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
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
            organization_id=9801,
            org_name="Sales Dual Unit Org",
            code="SDU",
            is_active=True,
        )
        comp = models.Company(
            id=9901,
            name="Sales Dual Unit Coir Mill",
            organization_id=9801,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp])
        db.commit()

        role = models.Role(
            name="Sales Dual Manager",
            code="SALES_DUAL_MGR",
            scope="company",
            organization_id=9801,
            company_id=9901,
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
                "inventory.stock.view",
            ],
        )

        pwd = auth.get_password_hash("TestPass123!")
        user = models.User(
            id=9951,
            username="sales_dual_mgr",
            hashed_password=pwd,
            role="Manager",
            organization_id=9801,
            company_id=9901,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add(user)
        db.commit()
        db.add(models.UserRole(user_id=user.id, role_id=role.id, organization_id=9801, company_id=9901))
        db.commit()

        customer = models.Client(
            company_id=9901,
            company_name="Coastal Coir Buyers",
            contact_person="Rajan",
            phone="9999999999",
            address="Pollachi",
        )
        ptype = models.ProductType(company_id=9901, name="Finished Goods")
        db.add_all([customer, ptype])
        db.commit()
        db.refresh(customer)
        db.refresh(ptype)

        # Product with auto_convert=True: 1 Bag = 50 KG
        prod = models.Product(
            company_id=9901,
            name="Coir Peat 50KG Bag",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit="Bag",
            conversion_factor=50.0,
            opening_stock_primary=500.0,
            opening_stock_secondary=10.0,
            stock_primary=500.0,
            stock_secondary=10.0,
            auto_convert=True,
        )
        db.add(prod)
        db.commit()
        db.refresh(prod)

        token = auth.create_access_token(
            {"sub": user.username, "user_id": user.id, "company_id": 9901, "organization_id": 9801}
        )
        yield {
            "db": db,
            "client_id": customer.id,
            "product_id": prod.id,
            "headers": {"Authorization": f"Bearer {token}", "X-Company-Id": "9901"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def test_sales_order_secondary_only_and_update_preserves_units(sales_dual_env):
    headers = sales_dual_env["headers"]
    db = sales_dual_env["db"]
    client_id = sales_dual_env["client_id"]
    product_id = sales_dual_env["product_id"]

    # 1. Create Sales Order supplying only secondary qty (2 Bags) & secondary price (₹1000 / Bag)
    res_create = client.post(
        "/sales/invoices",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": 0.0,
            "items": [
                {
                    "product_id": product_id,
                    "quantity": 0.0,
                    "unit_type": "KG",
                    "price_per_unit": 0.0,
                    "amount": 0.0,
                    "secondary_unit": "Bag",
                    "secondary_quantity": 2.0,
                    "secondary_price_per_unit": 1000.0,
                }
            ],
        },
    )
    assert res_create.status_code == 200, res_create.text
    inv = res_create.json()
    assert inv["total_amount"] == 2000.0
    assert len(inv["items"]) == 1
    it = inv["items"][0]
    assert it["quantity"] == 100.0
    assert it["price_per_unit"] == 20.0
    assert it["secondary_quantity"] == 2.0
    assert it["secondary_price_per_unit"] == 1000.0
    assert it["amount"] == 2000.0

    # Verify primary stock deducted by 100 KG (500 -> 400)
    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert prod.stock_primary == 400.0

    # 2. Update Sales Order to 3.5 Bags @ ₹1200 / Bag (= 175 KG @ ₹24 / KG = ₹4200)
    inv_id = inv["id"]
    res_update = client.put(
        f"/sales/invoices/{inv_id}",
        headers=headers,
        json={
            "client_id": client_id,
            "total_amount": 4200.0,
            "items": [
                {
                    "product_id": product_id,
                    "quantity": 175.0,
                    "unit_type": "KG",
                    "price_per_unit": 24.0,
                    "amount": 4200.0,
                    "secondary_unit": "Bag",
                    "secondary_quantity": 3.5,
                    "secondary_price_per_unit": 1200.0,
                }
            ],
        },
    )
    assert res_update.status_code == 200, res_update.text
    updated = res_update.json()
    assert updated["total_amount"] == 4200.0
    upd_it = updated["items"][0]
    assert upd_it["quantity"] == 175.0
    assert upd_it["secondary_unit"] == "Bag"
    assert upd_it["secondary_quantity"] == 3.5
    assert upd_it["secondary_price_per_unit"] == 1200.0

    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert prod.stock_primary == 325.0

    # 3. Delete restores full 175 KG stock (325 -> 500)
    res_del = client.delete(f"/sales/invoices/{inv_id}", headers=headers)
    assert res_del.status_code == 200, res_del.text
    db.expire_all()
    prod = db.query(models.Product).filter(models.Product.id == product_id).first()
    assert prod.stock_primary == 500.0
