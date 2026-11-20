import sys
sys.path.append('.')
import json
import models
from tenant_db_manager import get_registry_db
from collections import defaultdict

db = next(get_registry_db())

perms = db.query(models.Permission).all()
print(f"Total permissions: {len(perms)}")

perms_data = []
for p in perms:
    perms_data.append({
        "id": p.id,
        "permission_code": p.permission_code,
        "name": p.name,
        "module": p.module,
        "screen": p.screen,
        "tab_name": p.tab_name,
        "page_name": p.page_name,
        "action": p.action,
        "scope": p.scope,
        "description": p.description,
        "is_active": p.is_active
    })

roles = db.query(models.Role).all()
roles_data = []
for r in roles:
    rps = db.query(models.RolePermission).filter(models.RolePermission.role_id == r.id).all()
    roles_data.append({
        "id": r.id,
        "name": r.name,
        "code": r.code,
        "scope": r.scope,
        "organization_id": r.organization_id,
        "is_active": r.is_active,
        "permissions_count": len(rps),
        "permission_ids": [rp.permission_id for rp in rps]
    })

users = db.query(models.User).all()
users_data = []
for u in users:
    urs = db.query(models.UserRole).filter(models.UserRole.user_id == u.id).all()
    users_data.append({
        "id": u.id,
        "username": u.username,
        "role": u.role,
        "organization_id": u.organization_id,
        "company_id": u.company_id,
        "user_roles": [{
            "id": ur.user_role_id,
            "role_id": ur.role_id,
            "org_id": ur.organization_id,
            "comp_id": ur.company_id,
            "is_oa": ur.is_org_admin
        } for ur in urs]
    })

audit_dump = {
    "permissions": perms_data,
    "roles": roles_data,
    "users": users_data
}

with open("scratch_audit_dump.json", "w", encoding="utf-8") as f:
    json.dump(audit_dump, f, indent=2)

print("Saved scratch_audit_dump.json successfully!")
