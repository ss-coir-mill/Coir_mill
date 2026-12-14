import os
import sys
from datetime import datetime, timedelta
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

SCRATCH_DB = Path(
    os.environ.get(
        "TEST_INVENTORY_ADJUST_DB",
        Path(__file__).parent / ".pytest_inventory_adjust.db",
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
def inv_adjust_env():
    app.dependency_overrides[get_tenant_db] = database.get_db
    app.dependency_overrides[get_registry_db] = database.get_db
    models.Base.metadata.create_all(bind=database.engine)
    db = database.SessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        for tbl in (
            models.InventoryLedger,
            models.RawMaterialPurchase,
            models.ProductEntry,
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
            organization_id=9501,
            org_name="Inventory Adjust Org",
            code="IAO",
            is_active=True,
        )
        comp = models.Company(
            id=9601,
            name="Inventory Adjust Coir Mill",
            organization_id=9501,
            status="Active",
            is_active=True,
        )
        db.add_all([org, comp])
        db.commit()

        r_mgr = models.Role(
            name="Inventory Adjust Mgr",
            code="INV_ADJ_MGR",
            scope="company",
            organization_id=9501,
            company_id=9601,
            status="Active",
            is_active=True,
        )
        r_viewer = models.Role(
            name="Inventory Viewer",
            code="INV_VIEW_ONLY",
            scope="company",
            organization_id=9501,
            company_id=9601,
            status="Active",
            is_active=True,
        )
        db.add_all([r_mgr, r_viewer])
        db.commit()

        _grant_role_permissions(
            db,
            r_mgr.id,
            [
                "inventory.stock.view",
                "inventory.items.manage",
                "inventory.adjustments.view",
                "inventory.adjustments.create",
            ],
        )
        _grant_role_permissions(
            db,
            r_viewer.id,
            [
                "inventory.stock.view",
                "inventory.adjustments.view",
            ],
        )

        pwd = auth.get_password_hash("TestPass123!")
        u_mgr = models.User(
            id=9701,
            username="inv_adj_mgr",
            hashed_password=pwd,
            role="Manager",
            organization_id=9501,
            company_id=9601,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        u_viewer = models.User(
            id=9702,
            username="inv_adj_viewer",
            hashed_password=pwd,
            role="Viewer",
            organization_id=9501,
            company_id=9601,
            is_global_admin=False,
            is_active=True,
            status="Active",
        )
        db.add_all([u_mgr, u_viewer])
        db.commit()

        db.add_all(
            [
                models.UserRole(user_id=u_mgr.id, role_id=r_mgr.id, organization_id=9501, company_id=9601),
                models.UserRole(user_id=u_viewer.id, role_id=r_viewer.id, organization_id=9501, company_id=9601),
            ]
        )
        db.commit()

        ptype = models.ProductType(company_id=9601, name="Finished Goods")
        db.add(ptype)
        db.commit()
        db.refresh(ptype)

        # Product A: 1 Primary (Crate) = 10 Secondary (Pack) -> conversion_factor = 0.1
        prod_a = models.Product(
            company_id=9601,
            name="Coir Pack TenX",
            type_id=ptype.id,
            primary_unit="Crate",
            secondary_unit="Pack",
            conversion_factor=0.1,
            stock_primary=0.0,
        )
        # Product B: 1 Bag = 50 KG -> conversion_factor = 50.0
        prod_b = models.Product(
            company_id=9601,
            name="Coir Pith Block",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit="Bag",
            conversion_factor=50.0,
            stock_primary=100.0,
        )
        # Product C: Invalid conversion factor
        prod_c = models.Product(
            company_id=9601,
            name="Broken Ratio Item",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit="Bag",
            conversion_factor=0.0,
            stock_primary=10.0,
        )
        # Product D: Primary only (no secondary unit)
        prod_d = models.Product(
            company_id=9601,
            name="Single Unit Husk",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit=None,
            conversion_factor=1.0,
            stock_primary=20.0,
        )
        db.add_all([prod_a, prod_b, prod_c, prod_d])
        db.commit()
        for p in (prod_a, prod_b, prod_c, prod_d):
            db.refresh(p)

        mgr_token = auth.create_access_token(
            {"sub": u_mgr.username, "user_id": u_mgr.id, "company_id": 9601, "organization_id": 9501}
        )
        viewer_token = auth.create_access_token(
            {"sub": u_viewer.username, "user_id": u_viewer.id, "company_id": 9601, "organization_id": 9501}
        )

        yield {
            "db": db,
            "company_id": 9601,
            "prod_a": prod_a.id,
            "prod_b": prod_b.id,
            "prod_c": prod_c.id,
            "prod_d": prod_d.id,
            "mgr_headers": {"Authorization": f"Bearer {mgr_token}", "X-Company-Id": "9601"},
            "viewer_headers": {"Authorization": f"Bearer {viewer_token}", "X-Company-Id": "9601"},
        }
    finally:
        db.close()
        app.dependency_overrides.clear()


def test_bidirectional_primary_and_secondary_adjustments(inv_adjust_env):
    headers = inv_adjust_env["mgr_headers"]
    db = inv_adjust_env["db"]
    pid_a = inv_adjust_env["prod_a"]

    # 1. Enter Primary = 5 (1 Primary = 10 Secondary => conversion_factor=0.1 -> Secondary=50)
    res1 = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={
            "new_stock_primary": 5,
            "new_stock_secondary": 50,
            "last_edited_unit": "primary",
            "reason": "Opening Physical Count",
            "idempotency_key": "test-key-1",
        },
    )
    assert res1.status_code == 200, res1.text
    body1 = res1.json()
    assert body1["stock_primary"] == 5.0
    assert body1["stock_secondary"] == 50.0
    assert body1["diff"] == 5.0

    # 2. Switch to Secondary = 30 -> Primary = 3
    res2 = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={
            "new_stock_primary": 3,
            "new_stock_secondary": 30,
            "last_edited_unit": "secondary",
            "reason": "Cycle Count Shrinkage",
            "idempotency_key": "test-key-2",
        },
    )
    assert res2.status_code == 200, res2.text
    body2 = res2.json()
    assert body2["stock_primary"] == 3.0
    assert body2["stock_secondary"] == 30.0
    assert body2["diff"] == -2.0

    # 3. Decimal secondary entry only (Secondary = 75 -> Primary = 7.5)
    res3 = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={
            "new_stock_secondary": 75,
            "last_edited_unit": "secondary",
            "reason": "Secondary-Only Count",
            "idempotency_key": "test-key-3",
        },
    )
    assert res3.status_code == 200, res3.text
    body3 = res3.json()
    assert body3["stock_primary"] == 7.5
    assert body3["stock_secondary"] == 75.0
    assert body3["diff"] == 4.5

    # Verify audit trail preserves notes and both quantities
    ledgers = (
        db.query(models.InventoryLedger)
        .filter(
            models.InventoryLedger.item_id == pid_a,
            models.InventoryLedger.source_module == "Inventory Adjustment",
        )
        .order_by(models.InventoryLedger.id.asc())
        .all()
    )
    assert len(ledgers) == 3
    assert "7.5 Crate / 75 Pack" in ledgers[-1].notes
    assert ledgers[-1].transaction_type == "StockIn"


def test_bag_kg_conversion_and_reports_sync(inv_adjust_env):
    headers = inv_adjust_env["mgr_headers"]
    pid_b = inv_adjust_env["prod_b"]

    # 1 Bag = 50 KG. Secondary = 3.5 Bags -> Primary = 175 KG
    res = client.post(
        f"/inventory/products/{pid_b}/adjust-stock",
        headers=headers,
        json={
            "new_stock_primary": 175,
            "new_stock_secondary": 3.5,
            "last_edited_unit": "secondary",
            "reason": "Bag Audit",
            "idempotency_key": "bag-key-1",
        },
    )
    assert res.status_code == 200, res.text
    assert res.json()["stock_primary"] == 175.0
    assert res.json()["stock_secondary"] == 3.5
    assert res.json()["diff"] == 75.0

    # Verify product list and historical stock_at_date report reflect updated balance
    prods_res = client.get("/inventory/products", headers=headers)
    assert prods_res.status_code == 200
    prod_b_row = next(p for p in prods_res.json() if p["id"] == pid_b)
    assert prod_b_row["stock_primary"] == 175.0
    assert prod_b_row["conversion_factor"] == 50.0

    future_iso = (datetime.utcnow() + timedelta(days=1)).isoformat()
    stock_date_res = client.get(f"/inventory/stock_at_date?target_date={future_iso}", headers=headers)
    assert stock_date_res.status_code == 200
    hist_b = next(p for p in stock_date_res.json() if p["id"] == pid_b)
    assert hist_b["stock_primary"] == 175.0


def test_zero_reconciliation_persists_across_auto_reconcile(inv_adjust_env):
    headers = inv_adjust_env["mgr_headers"]
    db = inv_adjust_env["db"]
    pid_b = inv_adjust_env["prod_b"]

    # Add a historical purchase so bill-computed stock > 0
    pur = models.RawMaterialPurchase(
        company_id=9601,
        product_id=pid_b,
        unit_type="Primary",
        quantity_primary=100.0,
        date=datetime.utcnow(),
    )
    db.add(pur)
    db.commit()

    # Explicitly reconcile Product B down to 0
    res_zero = client.post(
        f"/inventory/products/{pid_b}/adjust-stock",
        headers=headers,
        json={
            "new_stock_primary": 0,
            "new_stock_secondary": 0,
            "last_edited_unit": "primary",
            "reason": "Cleared Warehouse",
            "idempotency_key": "zero-key-1",
        },
    )
    assert res_zero.status_code == 200, res_zero.text
    assert res_zero.json()["stock_primary"] == 0.0
    assert res_zero.json()["stock_secondary"] == 0.0

    # Normal screen-load auto-reconcile (force_from_bills=False) must NOT overwrite manual zero stock
    rec_res = client.post("/inventory/stock/reconcile?force_from_bills=false", headers=headers)
    assert rec_res.status_code == 200, rec_res.text
    prod_b_rec = next(p for p in rec_res.json()["products"] if p["id"] == pid_b)
    assert prod_b_rec["stock_primary"] == 0.0


def test_validation_and_duplicate_prevention_and_rbac(inv_adjust_env):
    headers = inv_adjust_env["mgr_headers"]
    viewer_headers = inv_adjust_env["viewer_headers"]
    db = inv_adjust_env["db"]
    pid_a = inv_adjust_env["prod_a"]
    pid_c = inv_adjust_env["prod_c"]
    pid_d = inv_adjust_env["prod_d"]

    # Inconsistent Primary & Secondary
    res_bad_pair = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={"new_stock_primary": 5, "new_stock_secondary": 30, "reason": "Bad Math"},
    )
    assert res_bad_pair.status_code == 400
    assert "do not match" in res_bad_pair.json()["detail"]

    # Negative Primary or Secondary
    res_neg_p = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={"new_stock_primary": -1, "reason": "Neg"},
    )
    assert res_neg_p.status_code == 400
    assert "negative" in res_neg_p.json()["detail"].lower()

    res_neg_s = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={"new_stock_secondary": -2.5, "reason": "Neg Sec"},
    )
    assert res_neg_s.status_code == 400

    # Invalid conversion ratio (conversion_factor <= 0)
    res_bad_conv = client.post(
        f"/inventory/products/{pid_c}/adjust-stock",
        headers=headers,
        json={"new_stock_primary": 10, "new_stock_secondary": 10, "reason": "Broken Conv"},
    )
    assert res_bad_conv.status_code == 400
    assert "conversion ratio" in res_bad_conv.json()["detail"].lower()

    # Primary-only product succeeds cleanly
    res_single = client.post(
        f"/inventory/products/{pid_d}/adjust-stock",
        headers=headers,
        json={"new_stock_primary": 42.5, "reason": "Primary Only Count"},
    )
    assert res_single.status_code == 200
    assert res_single.json()["stock_primary"] == 42.5
    assert res_single.json()["stock_secondary"] is None

    # Idempotency prevents duplicate adjustment entries
    before_count = (
        db.query(models.InventoryLedger)
        .filter(
            models.InventoryLedger.item_id == pid_a,
            models.InventoryLedger.source_module == "Inventory Adjustment",
        )
        .count()
    )
    r_dup1 = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={
            "new_stock_primary": 8,
            "new_stock_secondary": 80,
            "last_edited_unit": "primary",
            "reason": "Idempotency Check",
            "idempotency_key": "idem-unique-8",
        },
    )
    r_dup2 = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={
            "new_stock_primary": 8,
            "new_stock_secondary": 80,
            "last_edited_unit": "primary",
            "reason": "Idempotency Check",
            "idempotency_key": "idem-unique-8",
        },
    )
    assert r_dup1.status_code == 200 and r_dup1.json()["duplicate_prevented"] is False
    assert r_dup2.status_code == 200 and r_dup2.json()["duplicate_prevented"] is True

    after_count = (
        db.query(models.InventoryLedger)
        .filter(
            models.InventoryLedger.item_id == pid_a,
            models.InventoryLedger.source_module == "Inventory Adjustment",
        )
        .count()
    )
    assert after_count == before_count + 1

    # Unauthorized viewer receives 403
    res_forbidden = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=viewer_headers,
        json={"new_stock_primary": 1, "new_stock_secondary": 10},
    )
    assert res_forbidden.status_code == 403


def test_opening_stock_primary_secondary_and_reconcile(inv_adjust_env):
    headers = inv_adjust_env["mgr_headers"]
    db = inv_adjust_env["db"]
    pid_d = inv_adjust_env["prod_d"]

    # Create a product with auto_convert=False, secondary unit Bags, initial stock 10 KG
    prod = models.Product(
        company_id=9601,
        name="Opening Manual Coir",
        primary_unit="KG",
        secondary_unit="Bags",
        conversion_factor=30.0,
        auto_convert=False,
        stock_primary=10.0,
        stock_secondary=1.0,
        opening_stock_primary=0.0,
        opening_stock_secondary=0.0,
    )
    db.add(prod)
    db.commit()
    db.refresh(prod)

    # Set opening stock (100 KG / 4 Bags) and current stock (110 KG / 5 Bags) independently
    res = client.post(
        f"/inventory/products/{prod.id}/adjust-stock",
        headers=headers,
        json={
            "opening_stock_primary": 100.0,
            "opening_stock_secondary": 4.0,
            "new_stock_primary": 110.0,
            "new_stock_secondary": 5.0,
            "allow_independent_secondary": True,
            "reason": "Opening Stock Setup",
            "idempotency_key": "open-manual-1",
        },
    )
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["opening_stock_primary"] == 100.0
    assert body["opening_stock_secondary"] == 4.0
    assert body["stock_primary"] == 110.0
    assert body["stock_secondary"] == 5.0

    # Add a 25 KG purchase and run force_from_bills reconcile -> 100 opening + 25 purchase = 125 KG!
    pur = models.RawMaterialPurchase(
        company_id=9601,
        product_id=prod.id,
        unit_type="KG",
        quantity_primary=25.0,
        date=datetime.utcnow(),
    )
    db.add(pur)
    db.commit()
    rec = client.post("/inventory/stock/reconcile?force_from_bills=true", headers=headers)
    assert rec.status_code == 200, rec.text
    matched = next(p for p in rec.json()["products"] if p["id"] == prod.id)
    assert matched["stock_primary"] == 125.0

    # Single-unit product opening_stock_primary without new_stock_primary shifts current stock by delta
    res_shift = client.post(
        f"/inventory/products/{pid_d}/adjust-stock",
        headers=headers,
        json={
            "opening_stock_primary": 15.0,
            "reason": "Opening Only Delta",
            "idempotency_key": "open-delta-1",
        },
    )
    assert res_shift.status_code == 200, res_shift.text
    # Reconcile set pid_d (0 opening, 0 bills) to 0.0; setting opening_stock_primary=15 shifts pid_d to 15.0
    assert res_shift.json()["opening_stock_primary"] == 15.0
    assert res_shift.json()["stock_primary"] == 15.0
