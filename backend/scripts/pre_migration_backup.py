import os
import sys
import json
import datetime
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..'))

from database import SessionLocal
import models
from sqlalchemy import text

def run_backup():
    db = SessionLocal()
    timestamp = datetime.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_file = os.path.join(os.path.dirname(__file__), '..', 'backups', f"pre_migration_backup_{timestamp}.json")
    
    print(f"Starting pre-migration backup to: {backup_file}")
    
    tables_data = {}
    
    # 1. Roles
    roles = db.query(models.Role).all()
    tables_data["roles"] = [
        {
            "id": r.id,
            "code": getattr(r, "code", None),
            "name": r.name,
            "scope": getattr(r, "scope", None),
            "organization_id": getattr(r, "organization_id", None),
            "description": getattr(r, "description", None),
            "status": getattr(r, "status", None),
            "is_active": getattr(r, "is_active", True),
            "is_system_role": getattr(r, "is_system_role", False),
        }
        for r in roles
    ]
    print(f"  Backed up {len(tables_data['roles'])} roles")

    # 2. Permissions
    perms = db.query(models.Permission).all()
    tables_data["permissions"] = [
        {
            "id": p.id,
            "permission_code": p.permission_code,
            "module": p.module,
            "name": getattr(p, "name", None),
            "screen": getattr(p, "screen", None),
            "tab_name": getattr(p, "tab_name", None),
            "action": p.action,
            "description": getattr(p, "description", None),
            "scope": getattr(p, "scope", None),
            "is_active": getattr(p, "is_active", True),
        }
        for p in perms
    ]
    print(f"  Backed up {len(tables_data['permissions'])} permissions")

    # 3. Role Permissions
    rps = db.query(models.RolePermission).all()
    tables_data["role_permissions"] = [
        {
            "id": rp.id,
            "role_id": rp.role_id,
            "permission_id": rp.permission_id,
        }
        for rp in rps
    ]
    print(f"  Backed up {len(tables_data['role_permissions'])} role_permissions")

    # 4. User Roles
    urs = db.query(models.UserRole).all()
    tables_data["user_roles"] = [
        {
            "id": ur.id,
            "user_id": ur.user_id,
            "role_id": ur.role_id,
            "company_id": ur.company_id,
            "organization_id": getattr(ur, "organization_id", None),
            "is_active": ur.is_active,
        }
        for ur in urs
    ]
    print(f"  Backed up {len(tables_data['user_roles'])} user_roles")

    # 5. Users
    users = db.query(models.User).all()
    tables_data["users"] = [
        {
            "id": u.id,
            "username": u.username,
            "name": getattr(u, "name", None),
            "email": getattr(u, "email", None),
            "role": u.role,
            "is_global_admin": getattr(u, "is_global_admin", False),
            "organization_id": getattr(u, "organization_id", None),
            "company_id": getattr(u, "company_id", None),
            "status": getattr(u, "status", None),
            "is_active": getattr(u, "is_active", True),
        }
        for u in users
    ]
    print(f"  Backed up {len(tables_data['users'])} users")

    with open(backup_file, "w", encoding="utf-8") as f:
        json.dump(tables_data, f, indent=2)

    db.close()
    print(f"Pre-migration backup completed successfully: {os.path.abspath(backup_file)}")
    return backup_file

if __name__ == "__main__":
    run_backup()
