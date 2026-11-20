import os
import sys
import pytest

# Ensure backend directory is in python path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import models
from database import SessionLocal
import permission_registry
from permission_registry import PermissionDef, MASTER_PERMISSIONS, sync_permissions, validate_permissions, register_permission


def test_registry_structure_and_completeness():
    """Verify that all permissions in MASTER_PERMISSIONS are well-formed and unique."""
    assert len(MASTER_PERMISSIONS) == 88, f"Expected exactly 88 permissions, found {len(MASTER_PERMISSIONS)}"
    
    codes = set()
    for p in MASTER_PERMISSIONS:
        assert p.code, "Permission code cannot be empty"
        assert p.code not in codes, f"Duplicate permission code found: {p.code}"
        codes.add(p.code)
        
        assert p.name, f"Permission {p.code} must have a plain-English name"
        assert p.screen, f"Permission {p.code} must have a screen assignment"
        assert p.module, f"Permission {p.code} must have a module assignment"
        assert p.action, f"Permission {p.code} must have an action assignment"
        assert p.description, f"Permission {p.code} must have a plain-English description"
        assert p.scope in ("company", "organisation", "organization", "system"), f"Invalid scope on {p.code}: {p.scope}"
        assert isinstance(p.is_active, bool), f"Permission {p.code} must have a boolean is_active status"


def test_database_sync_and_idempotency():
    """Verify that database sync applies cleanly to MySQL and is strictly idempotent."""
    db = SessionLocal()
    try:
        # First sync
        res1 = sync_permissions(db)
        assert "active_total" in res1
        assert res1["active_total"] == 88
        
        # Second sync - must be completely idempotent (0 inserted, 0 updated)
        res2 = sync_permissions(db)
        assert res2["inserted"] == 0, f"Expected 0 inserts on rerun, got {res2['inserted']}"
        assert res2["updated"] == 0, f"Expected 0 updates on rerun, got {res2['updated']}"
        
        # Validation report
        val = validate_permissions(db)
        assert val["is_valid"] is True, f"Validation failed: missing={val.get('missing_from_database')}"
        assert len(val["missing_from_database"]) == 0
    finally:
        db.close()


def test_dynamic_future_permission_registration():
    """
    Verify that when a developer adds a new permission definition to the registry,
    it is automatically registered, discovered, and inserted into MySQL without breaking existing role assignments.
    """
    db = SessionLocal()
    test_code = "system.future_ai_tool.execute"
    try:
        # Register a simulated future permission
        new_def = PermissionDef(
            code=test_code,
            name="Execute Future AI Workflow",
            module="system",
            screen="Future AI Tools",
            action="execute",
            description="Allows administrators to run automated intelligent workflows.",
            scope="system",
            tab_name="Automations"
        )
        register_permission(new_def)
        
        # Run sync
        res = sync_permissions(db)
        assert res["inserted"] >= 1, "Future permission should have been automatically inserted into MySQL"
        
        # Verify it exists in DB
        db_perm = db.query(models.Permission).filter(models.Permission.permission_code == test_code).first()
        assert db_perm is not None
        assert db_perm.name == "Execute Future AI Workflow"
        assert db_perm.screen == "Future AI Tools"
        assert db_perm.tab_name == "Automations"
        assert db_perm.scope == "system"
        
    finally:
        # Clean up test artifact
        try:
            db.query(models.Permission).filter(models.Permission.permission_code == test_code).delete()
            db.commit()
            # Remove from MASTER_PERMISSIONS
            permission_registry.MASTER_PERMISSIONS = [p for p in permission_registry.MASTER_PERMISSIONS if p.code != test_code]
        except Exception:
            pass
        db.close()


def test_rbac_resolution_and_semantic_mapping():
    """Verify that RBACService has_permission correctly evaluates permissions for real users."""
    from rbac import RBACService
    
    db = SessionLocal()
    try:
        # User ID 1 is the platform SuperAdmin
        admin_user = db.query(models.User).filter(models.User.id == 1).first()
        assert admin_user is not None
        assert admin_user.role == "SuperAdmin"
        
        # SuperAdmin has universal access across all features
        assert RBACService.has_permission(db, admin_user, 1, "hr.attendance.permissions.manage") is True
        assert RBACService.has_permission(db, admin_user, 1, "sales.invoice.cancel") is True
        assert RBACService.has_permission(db, admin_user, 1, "database.provision") is True
        
        # A non-admin user (e.g. Siva, User ID 132) without system permissions cannot access database provision
        staff_user = db.query(models.User).filter(models.User.id == 132).first()
        if staff_user:
            has_perm = RBACService.has_permission(db, staff_user, 1, "database.provision")
            assert has_perm is False
    finally:
        db.close()
