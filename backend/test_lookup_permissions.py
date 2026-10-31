import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
import os
import sys

# Ensure backend directory is in path
sys.path.append(os.path.dirname(os.path.abspath(__file__)))

from main import app
import models, database, auth, rbac, permission_registry
from tenant_db_manager import get_tenant_db

client = TestClient(app)

def test_permission_registry_lookup_defaults():
    """Verify that default permission resolution gives correct permissions per level."""
    system_perms = permission_registry.get_default_permission_codes_for_level("system")
    org_perms = permission_registry.get_default_permission_codes_for_level("organisation")
    comp_perms = permission_registry.get_default_permission_codes_for_level("company")
    ro_perms = permission_registry.get_default_permission_codes_for_level("read_only")

    # System level has full lookup permissions
    assert "lookup.unit_of_measurement.create" in system_perms
    assert "lookup.customer_group.create" in system_perms
    assert "lookup.vendor_group.create" in system_perms
    assert "lookup.vehicle_type.create" in system_perms

    # Org and Company have lookup create permissions
    assert "lookup.unit_of_measurement.create" in org_perms
    assert "lookup.unit_of_measurement.create" in comp_perms

    # Read-only level has only read/view permissions and zero create/edit/delete
    assert "lookup.unit_of_measurement.view" in ro_perms
    assert "lookup.unit_of_measurement.create" not in ro_perms
    assert "lookup.unit_of_measurement.edit" not in ro_perms
    assert "lookup.unit_of_measurement.delete" not in ro_perms
    assert not any("create" in code for code in ro_perms if code.startswith("lookup."))
    assert not any("delete" in code for code in ro_perms if code.startswith("lookup."))


def test_lookup_endpoints_rbac_and_duplicates():
    """
    Test POST /config/items with:
    1. SuperAdmin / System Admin -> allowed.
    2. Duplicate item creation -> rejected with 400.
    3. Read-Only user -> rejected with 403.
    4. User without category permission -> rejected with 403.
    5. User with specific lookup permission -> allowed.
    """
    db = database.SessionLocal()
    try:
        # Create or fetch superadmin user
        super_admin = db.query(models.User).filter(models.User.username == "admin").first()
        if not super_admin:
            super_admin = models.User(
                username="admin",
                hashed_password=auth.get_password_hash("admin123"),
                role="SuperAdmin",
                is_global_admin=True,
                status="Active"
            )
            db.add(super_admin)
            db.commit()
            db.refresh(super_admin)

        # Create test company
        comp = db.query(models.Company).filter(models.Company.name == "Lookup Test Corp").first()
        if not comp:
            comp = models.Company(name="Lookup Test Corp", is_active=True, status="Active")
            db.add(comp)
            db.commit()
            db.refresh(comp)

        # 1. SuperAdmin creates a new UOM lookup item
        admin_token = auth.create_access_token({"sub": super_admin.username, "company_id": comp.id})
        headers = {"Authorization": f"Bearer {admin_token}", "X-Company-ID": str(comp.id)}

        test_item_name = "Metric Ton Test"
        # Cleanup if exists
        db.query(models.AppConfiguration).filter(
            models.AppConfiguration.company_id == comp.id,
            models.AppConfiguration.category == "Unit of Measurement",
            models.AppConfiguration.name == test_item_name
        ).delete()
        db.commit()

        resp = client.post(
            "/config/items",
            json={
                "category": "Unit of Measurement",
                "name": test_item_name,
                "scope": "company",
                "company_id": comp.id,
                "status": "Active"
            },
            headers=headers
        )
        assert resp.status_code == 200, f"Expected 200 got {resp.status_code}: {resp.text}"
        created_data = resp.json()
        assert created_data["name"] == test_item_name
        item_id = created_data["id"]

        # 2. Duplicate creation of the same name should be rejected with 400
        resp_dup = client.post(
            "/config/items",
            json={
                "category": "Unit of Measurement",
                "name": test_item_name,
                "scope": "company",
                "company_id": comp.id,
                "status": "Active"
            },
            headers=headers
        )
        assert resp_dup.status_code == 400
        assert "already exists" in resp_dup.text

        # 3. Read Only user is blocked with 403
        ro_user = db.query(models.User).filter(models.User.username == "ro_lookup_user").first()
        if not ro_user:
            ro_user = models.User(
                username="ro_lookup_user",
                hashed_password=auth.get_password_hash("pass123"),
                role="ReadOnly",
                status="Active"
            )
            db.add(ro_user)
            db.commit()
            db.refresh(ro_user)

        # Assign Read Only role
        ro_role = db.query(models.Role).filter(models.Role.code == "read_only").first()
        if not ro_role:
            ro_role = models.Role(name="Read Only", code="read_only", scope="company", status="Active")
            db.add(ro_role)
            db.commit()
            db.refresh(ro_role)

        ur = db.query(models.UserRole).filter(models.UserRole.user_id == ro_user.id, models.UserRole.company_id == comp.id).first()
        if not ur:
            ur = models.UserRole(user_id=ro_user.id, role_id=ro_role.id, company_id=comp.id, status="Active")
            db.add(ur)
            db.commit()

        ro_token = auth.create_access_token({"sub": ro_user.username, "company_id": comp.id})
        ro_headers = {"Authorization": f"Bearer {ro_token}", "X-Company-ID": str(comp.id)}

        resp_ro = client.post(
            "/config/items",
            json={
                "category": "Unit of Measurement",
                "name": "Forbidden UOM",
                "scope": "company",
                "company_id": comp.id,
                "status": "Active"
            },
            headers=ro_headers
        )
        assert resp_ro.status_code == 403, f"Expected 403 for ReadOnly, got {resp_ro.status_code}"

        # 4. User without specific category permission is blocked with 403
        test_user = db.query(models.User).filter(models.User.username == "custom_lookup_user").first()
        if not test_user:
            test_user = models.User(
                username="custom_lookup_user",
                hashed_password=auth.get_password_hash("pass123"),
                role="User",
                status="Active"
            )
            db.add(test_user)
            db.commit()
            db.refresh(test_user)

        # Create a custom role with only Vendor Group create permission, but NOT Unit of Measurement
        custom_role = db.query(models.Role).filter(models.Role.code == "custom_vendor_admin").first()
        if not custom_role:
            custom_role = models.Role(name="Custom Vendor Admin", code="custom_vendor_admin", scope="company", status="Active")
            db.add(custom_role)
            db.commit()
            db.refresh(custom_role)

        vg_perm = db.query(models.Permission).filter(models.Permission.permission_code == "lookup.vendor_group.create").first()
        assert vg_perm is not None, "lookup.vendor_group.create permission must exist in DB"

        # Wipe existing role permissions for this role and add only vendor group
        db.query(models.RolePermission).filter(models.RolePermission.role_id == custom_role.id).delete()
        db.add(models.RolePermission(role_id=custom_role.id, permission_id=vg_perm.id))
        db.commit()

        ur_custom = db.query(models.UserRole).filter(models.UserRole.user_id == test_user.id, models.UserRole.company_id == comp.id).first()
        if not ur_custom:
            ur_custom = models.UserRole(user_id=test_user.id, role_id=custom_role.id, company_id=comp.id, status="Active")
            db.add(ur_custom)
        else:
            ur_custom.role_id = custom_role.id
        db.commit()

        user_token = auth.create_access_token({"sub": test_user.username, "company_id": comp.id})
        user_headers = {"Authorization": f"Bearer {user_token}", "X-Company-ID": str(comp.id)}

        # Attempt to create Unit of Measurement -> should fail with 403
        resp_unauth = client.post(
            "/config/items",
            json={
                "category": "Unit of Measurement",
                "name": "Should Fail UOM",
                "scope": "company",
                "company_id": comp.id,
                "status": "Active"
            },
            headers=user_headers
        )
        assert resp_unauth.status_code == 403, f"Expected 403 for unauthorized lookup category, got {resp_unauth.status_code}"

        # 5. Attempt to create Vendor Group -> should succeed with 200
        vg_test_name = "Wholesale Vendors Test"
        db.query(models.AppConfiguration).filter(
            models.AppConfiguration.company_id == comp.id,
            models.AppConfiguration.category == "Vendor Group",
            models.AppConfiguration.name == vg_test_name
        ).delete()
        db.commit()

        resp_auth = client.post(
            "/config/items",
            json={
                "category": "Vendor Group",
                "name": vg_test_name,
                "scope": "company",
                "company_id": comp.id,
                "status": "Active"
            },
            headers=user_headers
        )
        assert resp_auth.status_code == 200, f"Expected 200 for permitted category, got {resp_auth.status_code}: {resp_auth.text}"
        assert resp_auth.json()["name"] == vg_test_name

        # Clean up created test items
        db.query(models.AppConfiguration).filter(
            models.AppConfiguration.id.in_([item_id, resp_auth.json()["id"]])
        ).delete(synchronize_session=False)
        db.commit()

    finally:
        db.close()

