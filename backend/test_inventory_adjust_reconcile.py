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
            models.InvoiceItem,
            models.Invoice,
            models.Client,
            models.Employee,
            models.InventoryLedger,
            models.RawMaterialPurchase,
            models.ProductEntry,
            models.RatioConfig,
            models.StockAdjustment,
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

        # Product A: 1 Primary (Crate) = 10 Secondary (Pack) -> conversion_factor = 0.1, auto_convert=True
        prod_a = models.Product(
            company_id=9601,
            name="Coir Pack TenX",
            type_id=ptype.id,
            primary_unit="Crate",
            secondary_unit="Pack",
            conversion_factor=0.1,
            auto_convert=True,
            opening_stock_primary=0.0,
            opening_stock_secondary=0.0,
            stock_primary=0.0,
        )
        # Product B: 1 Bag = 50 KG -> conversion_factor = 50.0, auto_convert=True
        prod_b = models.Product(
            company_id=9601,
            name="Coir Pith Block",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit="Bag",
            conversion_factor=50.0,
            auto_convert=True,
            opening_stock_primary=100.0,
            opening_stock_secondary=2.0,
            stock_primary=100.0,
            stock_secondary=2.0,
        )
        # Product C: Invalid conversion factor with auto_convert=True
        prod_c = models.Product(
            company_id=9601,
            name="Broken Ratio Item",
            type_id=ptype.id,
            primary_unit="KG",
            secondary_unit="Bag",
            conversion_factor=0.0,
            auto_convert=True,
            opening_stock_primary=10.0,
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
            auto_convert=True,
            opening_stock_primary=20.0,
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


def test_stock_adjustments_auto_convert_on_signed_idempotent_and_rbac(inv_adjust_env):
    """Covers positive/negative primary & secondary adjustments, Auto Convert ON, stock_at_date, direct overwrite block, idempotency, and RBAC."""
    headers = inv_adjust_env["mgr_headers"]
    viewer_headers = inv_adjust_env["viewer_headers"]
    db = inv_adjust_env["db"]
    pid_a = inv_adjust_env["prod_a"]
    pid_b = inv_adjust_env["prod_b"]
    pid_c = inv_adjust_env["prod_c"]
    pid_d = inv_adjust_env["prod_d"]

    # 1. Auto Convert ON (prod_a: 1 Crate = 10 Pack -> conversion_factor=0.1): +5 Crate -> +50 Pack
    res1 = client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 5,
            "adjustment_secondary": 50,
            "last_edited_unit": "primary",
            "reason": "Opening Physical Count",
            "adjustment_date": "2026-12-01",
            "idempotency_key": "test-key-1",
        },
    )
    assert res1.status_code == 200, res1.text
    b1 = res1.json()
    assert b1["stock_primary"] == pytest.approx(5.0)
    assert b1["stock_secondary"] == pytest.approx(50.0)
    assert b1["adjustment"]["previous_stock_primary"] == pytest.approx(0.0)
    assert b1["adjustment"]["new_stock_primary"] == pytest.approx(5.0)

    # 2. Negative Secondary Adjustment (Auto Convert ON): -20 Pack -> -2 Crate -> 3 Crate / 30 Pack
    res2 = client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_secondary": -20,
            "last_edited_unit": "secondary",
            "reason": "Cycle Count Shrinkage",
            "adjustment_date": "2026-12-02",
            "idempotency_key": "test-key-2",
        },
    )
    assert res2.status_code == 200, res2.text
    b2 = res2.json()
    assert b2["stock_primary"] == pytest.approx(3.0)
    assert b2["stock_secondary"] == pytest.approx(30.0)
    assert b2["adjustment"]["adjustment_primary"] == pytest.approx(-2.0)

    # 3. Direct Current Stock overwrite is strictly rejected (400), while editable Opening Stock updates cleanly
    res_block_cur = client.post(
        f"/inventory/products/{pid_a}/adjust-stock",
        headers=headers,
        json={"new_stock_primary": 999, "reason": "Direct overwrite attempt"},
    )
    assert res_block_cur.status_code == 400
    res_open_edit = client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={"opening_stock_primary": 1.0, "reason": "Editable opening update"},
    )
    assert res_open_edit.status_code == 200, res_open_edit.text
    assert res_open_edit.json()["opening_stock_primary"] == pytest.approx(1.0)
    assert res_open_edit.json()["stock_primary"] == pytest.approx(4.0)
    # Restore opening back to 0.0 so subsequent stock assertions remain exact
    assert client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={"opening_stock_primary": 0.0, "reason": "Restore opening"},
    ).status_code == 200

    # 4. Inconsistent Primary & Secondary with Auto Convert ON rejected (400)
    res_bad_pair = client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={"adjustment_primary": 5, "adjustment_secondary": 30, "reason": "Bad Math"},
    )
    assert res_bad_pair.status_code == 400

    # 5. Zero delta and empty reason rejected
    assert client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={"adjustment_primary": 0, "adjustment_secondary": 0, "reason": "No op"},
    ).status_code == 400
    assert client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=headers,
        json={"adjustment_primary": 1, "reason": "   "},
    ).status_code == 400

    # 6. Invalid conversion ratio (conversion_factor <= 0) with Auto Convert ON rejected
    res_bad_conv = client.post(
        f"/inventory/products/{pid_c}/stock-adjustments",
        headers=headers,
        json={"adjustment_primary": 10, "reason": "Broken Conv"},
    )
    assert res_bad_conv.status_code == 400

    # 7. Single-unit product positive & negative adjustment (opening=20 -> +22.5 -> 42.5)
    res_single = client.post(
        f"/inventory/products/{pid_d}/stock-adjustments",
        headers=headers,
        json={"adjustment_primary": 22.5, "reason": "Primary Only Add"},
    )
    assert res_single.status_code == 200, res_single.text
    assert res_single.json()["stock_primary"] == pytest.approx(42.5)
    assert res_single.json()["stock_secondary"] is None

    # 8. Idempotency prevents duplicate adjustment entries
    before_count = db.query(models.StockAdjustment).filter(models.StockAdjustment.product_id == pid_b).count()
    r_dup1 = client.post(
        f"/inventory/products/{pid_b}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 100,
            "adjustment_secondary": 2,
            "last_edited_unit": "primary",
            "reason": "Idempotency Check",
            "idempotency_key": "idem-unique-b-1",
        },
    )
    r_dup2 = client.post(
        f"/inventory/products/{pid_b}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 100,
            "adjustment_secondary": 2,
            "last_edited_unit": "primary",
            "reason": "Idempotency Check",
            "idempotency_key": "idem-unique-b-1",
        },
    )
    assert r_dup1.status_code == 200 and r_dup1.json()["duplicate_prevented"] is False
    assert r_dup2.status_code == 200 and r_dup2.json()["duplicate_prevented"] is True
    assert r_dup1.json()["stock_primary"] == pytest.approx(200.0)
    assert r_dup2.json()["stock_primary"] == pytest.approx(200.0)
    after_count = db.query(models.StockAdjustment).filter(models.StockAdjustment.product_id == pid_b).count()
    assert after_count == before_count + 1

    # 9. Reports & stock_at_date reflect adjustments accurately
    future_iso = (datetime.utcnow() + timedelta(days=1)).isoformat()
    stock_date_res = client.get(f"/inventory/stock_at_date?target_date={future_iso}", headers=headers)
    assert stock_date_res.status_code == 200
    hist_a = next(p for p in stock_date_res.json() if p["id"] == pid_a)
    assert hist_a["stock_primary"] == pytest.approx(3.0)
    assert hist_a["stock_secondary"] == pytest.approx(30.0)

    # 10. Unauthorized viewer receives 403 on write, 200 on read
    assert client.post(
        f"/inventory/products/{pid_a}/stock-adjustments",
        headers=viewer_headers,
        json={"adjustment_primary": 1, "reason": "Unauthorized"},
    ).status_code == 403
    assert client.get(f"/inventory/products/{pid_a}/stock-adjustments", headers=viewer_headers).status_code == 200


def test_brown_fiber_independent_units_legacy_lock_bypass_and_reversal_edit(inv_adjust_env):
    """Exact Section 7 Brown Fiber test case + Auto Convert OFF (4 examples) + reverse/correct + multi-company isolation."""
    headers = inv_adjust_env["mgr_headers"]
    db = inv_adjust_env["db"]

    mgr_role = db.query(models.Role).filter(models.Role.code == "INV_ADJ_MGR").first()
    _grant_role_permissions(
        db,
        mgr_role.id,
        [
            "inventory.items.manage",
            "inventory.movements.view",
            "purchases.orders.view",
            "purchases.orders.create",
            "purchases.orders.edit",
            "purchases.orders.cancel",
            "purchases.invoices.delete",
            "production.logs.view",
            "production.logs.create",
            "production.logs.edit",
            "production.logs.delete",
            "sales.invoices.view",
            "sales.invoices.create",
            "sales.invoices.edit",
            "sales.invoices.cancel",
        ],
    )
    invalidate_permissions_cache()

    ptype = db.query(models.ProductType).filter(models.ProductType.company_id == 9601).first()
    brown = models.Product(
        company_id=9601,
        name="Brown Fiber Verification",
        type_id=ptype.id,
        primary_unit="KG",
        secondary_unit="Bundles",
        conversion_factor=35.0,
        auto_convert=False,
        opening_stock_primary=4500.0,
        opening_stock_secondary=118.0,
        stock_primary=4500.0,  # Stale overwritten current stock
        stock_secondary=236.0,  # Stale overwritten current stock
    )
    emp = models.Employee(
        company_id=9601, name="Fiber Operator", designation="Op", wage_type="Daily", wage_rate=500.0
    )
    cli = models.Client(company_id=9601, company_name="Fiber Buyer", phone="9111111111")
    # Second isolated company with its own Brown Fiber product
    comp2 = models.Company(id=9602, name="Second Coir Mill", organization_id=9501, status="Active", is_active=True)
    brown_c2 = models.Product(
        company_id=9602,
        name="Brown Fiber Comp 2",
        type_id=ptype.id,
        primary_unit="KG",
        secondary_unit="Bundles",
        conversion_factor=35.0,
        auto_convert=False,
        opening_stock_primary=50.0,
        opening_stock_secondary=5.0,
        stock_primary=50.0,
        stock_secondary=5.0,
    )
    db.add_all([brown, emp, cli, comp2, brown_c2])
    db.flush()

    # Historical Ledger Entry #134 style lock (must NOT override new calculation!)
    db.add(models.InventoryLedger(
        company_id=9601,
        date="2026-12-18",
        item_id=brown.id,
        item_type="Product",
        transaction_type="StockIn",
        quantity=10497.5,
        source_module="Inventory Adjustment",
        source_record_id=brown.id,
        notes="Stock Adjustment: Physical Stock Reconciliation (4500 KG / 236 Bundles)",
        created_at="2026-12-18T10:00:00",
    ))

    # Recorded Production: 6,300 KG / 180 Bundles
    db.add(models.ProductEntry(
        company_id=9601,
        product_id=brown.id,
        quantity_entered=180.0,
        unit_type="Secondary",
        quantity_primary_produced=6300.0,
        handled_by_employee_id=emp.id,
        date=datetime(2026, 12, 10),
    ))
    # Recorded Sales: 11,892.5 KG / 327 Bundles
    inv = models.Invoice(
        company_id=9601,
        client_id=cli.id,
        date=datetime(2026, 12, 13),
        total_amount=100000.0,
        payment_status="Paid",
    )
    db.add(inv)
    db.flush()
    db.add(models.InvoiceItem(
        company_id=9601,
        invoice_id=inv.id,
        product_id=brown.id,
        quantity=11892.5,
        unit_type="KG",
        price_per_unit=10.0,
        amount=118925.0,
        secondary_unit="Bundles",
        secondary_quantity=327.0,
    ))
    db.commit()

    # 1. Before adjustment: GET /products and /stock-breakdown show -1,092.5 KG / -29 Bundles (Opening Stock untouched)
    bd_before = client.get(f"/inventory/products/{brown.id}/stock-breakdown", headers=headers)
    assert bd_before.status_code == 200, bd_before.text
    bdj = bd_before.json()
    assert bdj["opening_stock_primary"] == pytest.approx(4500.0)
    assert bdj["opening_stock_secondary"] == pytest.approx(118.0)
    assert bdj["production_primary"] == pytest.approx(6300.0)
    assert bdj["production_secondary"] == pytest.approx(180.0)
    assert bdj["sales_primary"] == pytest.approx(11892.5)
    assert bdj["sales_secondary"] == pytest.approx(327.0)
    assert bdj["computed_stock_primary"] == pytest.approx(-1092.5)
    assert bdj["computed_stock_secondary"] == pytest.approx(-29.0)

    # 2. Apply Stock Adjustment: Primary +1,100 KG, Secondary +30 Bundles -> Expected: 7.5 KG / 1 Bundle
    adj_res = client.post(
        f"/inventory/products/{brown.id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 1100.0,
            "adjustment_secondary": 30.0,
            "reason": "Opening reconciliation adjustment",
            "adjustment_date": "2026-12-19",
            "idempotency_key": "brown-fiber-adj-1",
        },
    )
    assert adj_res.status_code == 200, adj_res.text
    aj = adj_res.json()
    assert aj["stock_primary"] == pytest.approx(7.5)
    assert aj["stock_secondary"] == pytest.approx(1.0)
    assert aj["opening_stock_primary"] == pytest.approx(4500.0)
    assert aj["opening_stock_secondary"] == pytest.approx(118.0)
    assert aj["adjustment"]["previous_stock_primary"] == pytest.approx(-1092.5)
    assert aj["adjustment"]["previous_stock_secondary"] == pytest.approx(-29.0)
    assert aj["adjustment"]["new_stock_primary"] == pytest.approx(7.5)
    assert aj["adjustment"]["new_stock_secondary"] == pytest.approx(1.0)
    adj1_id = aj["adjustment"]["id"]

    # 3. Auto Convert OFF independence: Primary-only (+10 KG, 0 Bundles) -> 17.5 KG / 1 Bundle
    res_pri_only = client.post(
        f"/inventory/products/{brown.id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 10.0,
            "adjustment_secondary": 0.0,
            "reason": "Primary only add",
            "adjustment_date": "2026-12-19",
        },
    )
    assert res_pri_only.status_code == 200
    assert res_pri_only.json()["stock_primary"] == pytest.approx(17.5)
    assert res_pri_only.json()["stock_secondary"] == pytest.approx(1.0)

    # 4. Secondary-only (0 KG, +1 Bundle) -> 17.5 KG / 2 Bundles
    res_sec_only = client.post(
        f"/inventory/products/{brown.id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 0.0,
            "adjustment_secondary": 1.0,
            "reason": "Secondary only add",
            "adjustment_date": "2026-12-19",
        },
    )
    assert res_sec_only.status_code == 200
    assert res_sec_only.json()["stock_primary"] == pytest.approx(17.5)
    assert res_sec_only.json()["stock_secondary"] == pytest.approx(2.0)
    adj_sec_id = res_sec_only.json()["adjustment"]["id"]

    # 5. Negative Primary & Secondary adjustment (-5 KG, -1 Bundle) -> 12.5 KG / 1 Bundle
    res_neg = client.post(
        f"/inventory/products/{brown.id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": -5.0,
            "adjustment_secondary": -1.0,
            "reason": "Damaged fiber removal",
            "adjustment_date": "2026-12-19",
        },
    )
    assert res_neg.status_code == 200
    assert res_neg.json()["stock_primary"] == pytest.approx(12.5)
    assert res_neg.json()["stock_secondary"] == pytest.approx(1.0)

    # 6. Reverse Secondary-only adjustment (removes +1 Bundle -> 12.5 KG / 0 Bundles), keeping audit row
    rev_res = client.post(
        f"/inventory/stock-adjustments/{adj_sec_id}/reverse",
        headers=headers,
        json={"reason": "Wrong secondary count"},
    )
    assert rev_res.status_code == 200, rev_res.text
    assert rev_res.json()["stock_primary"] == pytest.approx(12.5)
    assert rev_res.json()["stock_secondary"] == pytest.approx(0.0)
    assert rev_res.json()["reversed_adjustment"]["is_reversed"] is True

    # 7. Correct (edit) Primary-only +10 KG adjustment -> +15 KG instead -> 17.5 KG / 0 Bundles
    pri_adj_id = res_pri_only.json()["adjustment"]["id"]
    corr_res = client.put(
        f"/inventory/stock-adjustments/{pri_adj_id}",
        headers=headers,
        json={
            "adjustment_primary": 15.0,
            "adjustment_secondary": 0.0,
            "reason": "Corrected weight count",
            "adjustment_date": "2026-12-19",
        },
    )
    assert corr_res.status_code == 200, corr_res.text
    assert corr_res.json()["stock_primary"] == pytest.approx(17.5)
    assert corr_res.json()["reversed_adjustment"]["status"] == "Corrected"
    assert corr_res.json()["replacement_adjustment"]["replaces_adjustment_id"] == pri_adj_id

    # 8. Purchase after adjustments (+100 KG / +3 Bundles) & Product list/reconcile stay consistent (117.5 KG / 3 Bundles)
    assert client.post(
        "/inventory/raw_materials",
        headers=headers,
        json={
            "product_id": brown.id,
            "quantity_primary": 100.0,
            "quantity_secondary": 3.0,
            "cost": 3000.0,
            "paid_amount": 0.0,
            "supplier": "Coir Supplier",
        },
    ).status_code == 200
    all_prods = client.get("/inventory/products", headers=headers).json()
    b_row = next(p for p in all_prods if p["id"] == brown.id)
    assert b_row["stock_primary"] == pytest.approx(117.5)
    assert b_row["stock_secondary"] == pytest.approx(3.0)
    # Company 2 product must NOT be leaked or modified
    assert all(p["id"] != brown_c2.id for p in all_prods)
    assert client.get(f"/inventory/products/{brown_c2.id}/stock-breakdown", headers=headers).status_code == 404
    # First adjustment audit record remains preserved with full history
    hist = client.get(f"/inventory/products/{brown.id}/stock-adjustments", headers=headers).json()
    assert any(a["id"] == adj1_id for a in hist)
    # Ledger history includes the adjustment & reversal entries
    led = client.get(f"/inventory/ledger?product_id={brown.id}", headers=headers).json()
    assert any(r["source_module"] == "Stock Adjustment" for r in led)
    assert any(r["source_module"] == "Stock Adjustment (Reversal)" for r in led)


def test_auto_current_stock_opening_plus_purchases_plus_production_minus_sales(inv_adjust_env):
    headers = inv_adjust_env["mgr_headers"]
    db = inv_adjust_env["db"]
    mgr_role = db.query(models.Role).filter(models.Role.code == "INV_ADJ_MGR").first()
    _grant_role_permissions(
        db,
        mgr_role.id,
        [
            "inventory.items.manage",
            "inventory.movements.view",
            "purchases.orders.view",
            "purchases.orders.create",
            "purchases.orders.edit",
            "purchases.orders.cancel",
            "purchases.invoices.delete",
            "production.logs.view",
            "production.logs.create",
            "production.logs.edit",
            "production.logs.delete",
            "sales.invoices.view",
            "sales.invoices.create",
            "sales.invoices.edit",
            "sales.invoices.cancel",
        ],
    )
    invalidate_permissions_cache()

    ptype = db.query(models.ProductType).filter(models.ProductType.company_id == 9601).first()
    rm_prod = models.Product(
        company_id=9601,
        name="Raw Husk Auto",
        type_id=ptype.id,
        primary_unit="KG",
        secondary_unit="Bag",
        conversion_factor=50.0,
        auto_convert=True,
        opening_stock_primary=0.0,
        opening_stock_secondary=0.0,
        stock_primary=0.0,
        stock_secondary=0.0,
    )
    fg_prod = models.Product(
        company_id=9601,
        name="Coir Yarn Auto",
        type_id=ptype.id,
        primary_unit="KG",
        secondary_unit="Bundle",
        conversion_factor=25.0,
        auto_convert=True,
        opening_stock_primary=100.0,
        opening_stock_secondary=4.0,
        stock_primary=100.0,
        stock_secondary=4.0,
    )
    emp = models.Employee(
        company_id=9601,
        name="Prod Operator",
        designation="Operator",
        wage_type="Daily",
        wage_rate=500.0,
    )
    cli = models.Client(
        company_id=9601,
        company_name="Auto Stock Client",
    )
    db.add_all([rm_prod, fg_prod, emp, cli])
    db.commit()
    for obj in (rm_prod, fg_prod, emp, cli):
        db.refresh(obj)

    # 1. Record Purchase (+50 KG -> 150 KG / 6 Bundles) via Purchase endpoint
    res_pur = client.post(
        "/inventory/raw_materials",
        headers=headers,
        json={
            "product_id": fg_prod.id,
            "quantity_primary": 50.0,
            "quantity_secondary": 2.0,
            "cost": 2500.0,
            "paid_amount": 0.0,
            "supplier": "Local Grower",
        },
    )
    assert res_pur.status_code == 200, res_pur.text
    pur_id = res_pur.json()["id"]

    # 2. Record Production (+75 KG -> 225 KG / 9 Bundles)
    res_prod = client.post(
        "/inventory/production",
        headers=headers,
        json={
            "product_id": fg_prod.id,
            "quantity_entered": 3.0,
            "unit_type": "Secondary",
            "handled_by_employee_id": emp.id,
        },
    )
    assert res_prod.status_code == 200, res_prod.text
    prod_entry_id = res_prod.json()["id"]

    # 4. Record Sales Invoice (-25 KG -> 200 KG / 8 Bundles)
    res_sale = client.post(
        "/sales/invoices",
        headers=headers,
        json={
            "client_id": cli.id,
            "total_amount": 1500.0,
            "items": [
                {
                    "product_id": fg_prod.id,
                    "quantity": 25.0,
                    "unit_type": "KG",
                    "price_per_unit": 60.0,
                    "amount": 1500.0,
                }
            ],
        },
    )
    assert res_sale.status_code == 200, res_sale.text
    inv_id = res_sale.json()["id"]

    def _get_fg():
        rows = client.get("/inventory/products", headers=headers).json()
        return next(p for p in rows if p["id"] == fg_prod.id)

    fg_now = _get_fg()
    # 100 Opening + 50 Purchase + 75 Production - 25 Sales = 200 KG (8 Bundles)
    assert fg_now["stock_primary"] == pytest.approx(200.0)
    assert fg_now["stock_secondary"] == pytest.approx(8.0)

    # 5. Add a +50 KG Stock Adjustment (replaces manual overwrite!) -> 100 Open + 50 Pur + 75 Prod - 25 Sales + 50 Adj = 250 KG (10 Bundles)
    res_adj = client.post(
        f"/inventory/products/{fg_prod.id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 50.0,
            "adjustment_secondary": 2.0,
            "reason": "Additional found bundles",
            "adjustment_date": "2026-12-19",
            "idempotency_key": "auto-adj-fg-2",
        },
    )
    assert res_adj.status_code == 200, res_adj.text
    fg_after_adj = _get_fg()
    assert fg_after_adj["opening_stock_primary"] == pytest.approx(100.0)
    assert fg_after_adj["stock_primary"] == pytest.approx(250.0)
    assert fg_after_adj["stock_secondary"] == pytest.approx(10.0)

    # 6. Auto-reconcile preserves 250 KG cleanly
    rec = client.post("/inventory/stock/reconcile?force_from_bills=false", headers=headers)
    assert rec.status_code == 200, rec.text
    fg_rec = next(p for p in rec.json()["products"] if p["id"] == fg_prod.id)
    assert fg_rec["stock_primary"] == pytest.approx(250.0)
    assert fg_rec["stock_secondary"] == pytest.approx(10.0)

    # 7. Delete Production (-75), update Purchase (+50 -> +25) -> 100 Open + 25 Pur - 25 Sales + 50 Adj = 150 KG (6 Bundles)
    assert client.delete(f"/inventory/production/{prod_entry_id}", headers=headers).status_code == 200
    assert client.put(
        f"/inventory/raw_materials/{pur_id}",
        headers=headers,
        json={"quantity_primary": 25.0, "quantity_secondary": 1.0},
    ).status_code == 200
    fg_final = _get_fg()
    assert fg_final["stock_primary"] == pytest.approx(150.0)
    assert fg_final["stock_secondary"] == pytest.approx(6.0)
    assert client.delete(f"/sales/invoices/{inv_id}", headers=headers).status_code == 200
    assert _get_fg()["stock_primary"] == pytest.approx(175.0)


def test_opening_balance_unlocks_legacy_adjustment_and_sync_mutations_recalculate_stock(inv_adjust_env):
    """Covers historical manual adjustments, raw material ratio consumption, /sync/* mutations, and stock breakdown."""
    headers = inv_adjust_env["mgr_headers"]
    db = inv_adjust_env["db"]
    mgr_role = db.query(models.Role).filter(models.Role.code == "INV_ADJ_MGR").first()
    _grant_role_permissions(
        db,
        mgr_role.id,
        [
            "purchases.orders.view",
            "purchases.orders.create",
            "purchases.orders.edit",
            "production.logs.view",
            "production.logs.create",
            "production.logs.edit",
            "production.logs.delete",
            "sales.invoices.view",
            "sales.invoices.create",
            "sales.invoices.edit",
        ],
    )
    invalidate_permissions_cache()

    pt = db.query(models.ProductType).filter(models.ProductType.company_id == 9601).first()
    rm_prod = models.Product(
        company_id=9601,
        name="Coir Fiber RM Sync",
        type_id=pt.id,
        primary_unit="KG",
        secondary_unit="Bales",
        conversion_factor=30.0,
        auto_convert=True,
        opening_stock_primary=200.0,
        opening_stock_secondary=200.0 / 30.0,
        stock_primary=200.0,
        stock_secondary=200.0 / 30.0,
        default_purchase_price=40.0,
    )
    fg_prod = models.Product(
        company_id=9601,
        name="Curled Rope FG Sync",
        type_id=pt.id,
        primary_unit="KG",
        secondary_unit="Coils",
        conversion_factor=50.0,
        auto_convert=True,
        opening_stock_primary=10.0,
        opening_stock_secondary=0.2,
        stock_primary=10.0,
        stock_secondary=0.2,
        default_selling_price=90.0,
    )
    db.add_all([rm_prod, fg_prod])
    db.flush()

    # Configure ratio: 1 Coil (50 KG) FG consumes 60 KG RM
    ratio = models.RatioConfig(
        company_id=9601,
        product_id=fg_prod.id,
        raw_material_product_id=rm_prod.id,
        fg_qty=1.0,
        fg_unit_type="Secondary",
        rm_qty=60.0,
        rm_unit_type="Primary",
    )
    cli = models.Client(
        company_id=9601,
        company_name="Sync Sales Client",
        contact_person="Ravi",
        phone="9000000002",
    )
    db.add_all([ratio, cli])
    db.flush()

    # Simulate a legacy manual 'Inventory Adjustment' that previously locked both products
    db.add_all([
        models.InventoryLedger(
            company_id=9601,
            date="2026-11-01",
            item_id=rm_prod.id,
            item_type="Product",
            transaction_type="StockIn",
            quantity=0.0,
            source_module="Inventory Adjustment",
            source_record_id=rm_prod.id,
            notes="Legacy manual adjustment",
            created_at="2026-11-01T10:00:00",
        ),
        models.InventoryLedger(
            company_id=9601,
            date="2026-11-01",
            item_id=fg_prod.id,
            item_type="Product",
            transaction_type="StockIn",
            quantity=0.0,
            source_module="Inventory Adjustment",
            source_record_id=fg_prod.id,
            notes="Legacy manual adjustment",
            created_at="2026-11-01T10:00:00",
        ),
    ])
    db.commit()
    rm_id, fg_id, cli_id = rm_prod.id, fg_prod.id, cli.id

    # 1. Insert Raw Material Purchase (+300 KG RM) via /sync/insert
    ins_pur = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "raw_material_purchases",
            "values": {
                "product_id": rm_id,
                "supplier": "Sync Vendor",
                "quantity_primary": 300.0,
                "quantity_secondary": 10.0,
                "total_amount": 12000.0,
                "date": "2026-12-01",
            },
        },
    )
    assert ins_pur.status_code == 200, ins_pur.text
    pur_id = ins_pur.json()["id"]

    # 2. Insert Production Entry (2 Coils = 100 KG FG -> consumes 120 KG RM) via /sync/insert
    ins_prod = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "product_entries",
            "values": {
                "product_id": fg_id,
                "quantity_entered": 2.0,
                "unit_type": "Secondary",
                "quantity_primary_produced": 0.0,
                "date": "2026-12-02",
            },
        },
    )
    assert ins_prod.status_code == 200, ins_prod.text
    pe_id = ins_prod.json()["id"]

    # 3. Insert Sales Invoice + Invoice Item (-25 KG FG) via /sync/insert
    ins_inv = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "invoices",
            "values": {
                "invoice_number": "INV-SYNC-001",
                "client_id": cli_id,
                "date": "2026-12-03",
                "grand_total": 2250.0,
                "payment_status": "Unpaid",
            },
        },
    )
    assert ins_inv.status_code == 200, ins_inv.text
    inv_id = ins_inv.json()["id"]
    ins_item = client.post(
        "/sync/insert",
        headers=headers,
        json={
            "table": "invoice_items",
            "values": {
                "invoice_id": inv_id,
                "product_id": fg_id,
                "product_name": "Curled Rope FG Sync",
                "quantity": 25.0,
                "unit_type": "KG",
                "price": 90.0,
                "total": 2250.0,
            },
        },
    )
    assert ins_item.status_code == 200, ins_item.text

    # 4. Add Stock Adjustments on RM (+50 KG) & FG (+30 KG) despite legacy 'Inventory Adjustment' ledger row!
    adj_rm = client.post(
        f"/inventory/products/{rm_id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 50.0,
            "reason": "RM Sync Adjustment",
            "idempotency_key": "unlock-rm-op-1",
        },
    )
    assert adj_rm.status_code == 200, adj_rm.text
    # Expected RM stock: 200 Open + 300 Purchase - 120 Consumption + 50 Adj = 430 KG
    assert adj_rm.json()["stock_primary"] == pytest.approx(430.0)
    assert adj_rm.json()["opening_stock_primary"] == pytest.approx(200.0)

    adj_fg = client.post(
        f"/inventory/products/{fg_id}/stock-adjustments",
        headers=headers,
        json={
            "adjustment_primary": 30.0,
            "reason": "FG Sync Adjustment",
            "idempotency_key": "unlock-fg-op-1",
        },
    )
    assert adj_fg.status_code == 200, adj_fg.text
    # Expected FG stock: 10 Open + 100 Production - 25 Sales + 30 Adj = 115 KG
    assert adj_fg.json()["stock_primary"] == pytest.approx(115.0)

    # 5. Check breakdown endpoint
    bd_rm = client.get(f"/inventory/products/{rm_id}/stock-breakdown", headers=headers)
    assert bd_rm.status_code == 200, bd_rm.text
    assert bd_rm.json()["opening_stock_primary"] == pytest.approx(200.0)
    assert bd_rm.json()["purchases_primary"] == pytest.approx(300.0)
    assert bd_rm.json()["rm_consumption_primary"] == pytest.approx(120.0)
    assert bd_rm.json()["adjustments_primary"] == pytest.approx(50.0)
    assert bd_rm.json()["computed_stock_primary"] == pytest.approx(430.0)
    assert bd_rm.json()["has_manual_adjustment"] is False

    # 6. Now /sync/update on purchase (300 -> 350 KG) and /sync/delete on production entry automatically update both RM and FG!
    upd_pur = client.post(
        "/sync/update",
        headers=headers,
        json={
            "table": "raw_material_purchases",
            "values": {"quantity_primary": 350.0},
            "where": "id = ?",
            "where_args": [pur_id],
        },
    )
    assert upd_pur.status_code == 200, upd_pur.text
    prods = client.get("/inventory/products", headers=headers).json()
    # 200 Open + 350 Purchase - 120 Consumption + 50 Adj = 480 KG
    assert next(p for p in prods if p["id"] == rm_id)["stock_primary"] == pytest.approx(480.0)

    del_pe = client.post(
        "/sync/delete",
        headers=headers,
        json={"table": "product_entries", "where": "id = ?", "where_args": [pe_id]},
    )
    assert del_pe.status_code == 200, del_pe.text
    prods_after = client.get("/inventory/products", headers=headers).json()
    # RM: 200 + 350 - 0 + 50 = 600 KG; FG: 10 + 0 - 25 + 30 = 15 KG
    assert next(p for p in prods_after if p["id"] == rm_id)["stock_primary"] == pytest.approx(600.0)
    assert next(p for p in prods_after if p["id"] == fg_id)["stock_primary"] == pytest.approx(15.0)


