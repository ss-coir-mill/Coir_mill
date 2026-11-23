import sys, os
sys.path.insert(0, os.path.abspath('backend'))
from database import SessionLocal
import models
from permission_registry import ROLE_PRESETS
from rbac import invalidate_permissions_cache

db = SessionLocal()

try:
    # 1. Fix Role 362 code
    r362 = db.query(models.Role).filter(models.Role.id == 362).first()
    if r362:
        print(f"Updating Role 362: was name={r362.name}, code={r362.code}")
        r362.code = "supervisor"
        r362.name = "Supervisor"
        db.flush()
        print(f"Role 362 updated to name={r362.name}, code={r362.code}")

    # Build code to id lookup
    all_perms = db.query(models.Permission).all()
    perm_by_code = {p.permission_code: p.id for p in all_perms if p.permission_code}

    def sync_role(role_id, role_name, target_codes):
        role = db.query(models.Role).filter(models.Role.id == role_id).first()
        if not role:
            print(f"Role {role_id} not found!")
            return
        
        # Existing perm ids for this role
        existing_rp = db.query(models.RolePermission).filter(models.RolePermission.role_id == role_id).all()
        existing_pids = {rp.permission_id for rp in existing_rp}
        
        added = 0
        for code in target_codes:
            pid = perm_by_code.get(code)
            if pid and pid not in existing_pids:
                db.add(models.RolePermission(
                    role_id=role_id,
                    role_name=role.name,
                    permission_id=pid
                ))
                existing_pids.add(pid)
                added += 1
        db.flush()
        total = db.query(models.RolePermission).filter(models.RolePermission.role_id == role_id).count()
        print(f"Role {role_id} ({role.name}): added {added} new permissions, total={total}")

    # 2. Sync Manager (361)
    sync_role(361, "Manager", ROLE_PRESETS["manager"]["permissions"])

    # 3. Sync Supervisor (362)
    sync_role(362, "Supervisor", ROLE_PRESETS["supervisor"]["permissions"])

    # 4. Sync OrgAdmin (2)
    org_admin_extras = [
        "hr.attendance.mark", "hr.attendance.view", "hr.employees.verify",
        "hr.job_work.view", "hr.job_work.create", "hr.job_work.edit", "hr.job_work.delete",
        "hr.advances.view", "hr.advances.create", "hr.payroll.view"
    ]
    sync_role(2, "OrgAdmin", org_admin_extras)

    # 5. Sync Owner (99995)
    owner_extras = [
        "hr.attendance.mark", "hr.attendance.view", "hr.employees.verify",
        "hr.advances.view", "hr.advances.create", "hr.payroll.view"
    ]
    sync_role(99995, "Owner", owner_extras)

    # 6. Sync CEO (100010)
    sync_role(100010, "CEO", ["hr.attendance.mark", "hr.employees.verify"])

    # 7. Sync SuperAdmin (1)
    sync_role(1, "SuperAdmin", ["hr.employees.verify", "hr.attendance.mark"])

    db.commit()
    invalidate_permissions_cache()
    print("\nRole permissions committed and permissions cache invalidated successfully!")

except Exception as e:
    db.rollback()
    print("Error fixing role permissions:", e)
    raise e
finally:
    db.close()
