import os
import sys
from dotenv import load_dotenv

load_dotenv(".env")
load_dotenv("backend/.env")

from sqlalchemy import create_engine, text

DATABASE_URL = os.getenv("DATABASE_URL")
if not DATABASE_URL:
    print("ERROR: DATABASE_URL not found in backend/.env")
    sys.exit(1)

engine = create_engine(DATABASE_URL)

def grant_permissions():
    with engine.connect() as conn:
        # 1. Fetch all universal_assets permissions
        perms = conn.execute(text("""
            SELECT id, permission_code, module, action, scope
            FROM permissions
            WHERE module = 'universal_assets'
        """)).fetchall()

        print(f"Found {len(perms)} universal_assets permissions:")
        for p in perms:
            print(f"  ID {p[0]}: {p[1]} (scope={p[4]})")

        # 2. Grant all universal_assets permissions to SuperAdmin (role_id = 1)
        role_1 = conn.execute(text("SELECT id, name FROM roles WHERE id = 1")).fetchone()
        if role_1:
            print(f"\nAssigning all {len(perms)} permissions to Role {role_1[0]} ({role_1[1]}):")
            for p in perms:
                exists = conn.execute(text("""
                    SELECT id FROM role_permissions
                    WHERE role_id = 1 AND permission_id = :pid
                """), {"pid": p[0]}).fetchone()
                if not exists:
                    conn.execute(text("""
                        INSERT INTO role_permissions (role_id, permission_id, created_at)
                        VALUES (1, :pid, NOW())
                    """), {"pid": p[0]})
                    print(f"  [+] Granted {p[1]} to SuperAdmin")
                else:
                    print(f"  [=] Already has {p[1]}")
            conn.commit()

        # 3. Grant company-level universal_assets permissions to Admin (role_id = 3)
        role_3 = conn.execute(text("SELECT id, name FROM roles WHERE id = 3")).fetchone()
        if role_3:
            admin_allowed_actions = {
                "view", "create", "edit", "maintenance.view", "maintenance.create",
                "maintenance.edit", "report.view", "document.view", "document.upload",
                "document.edit", "document.download", "category.view", "category.add",
                "category.edit", "config.view", "form_builder.manage", "lookup_library.view",
                "templates.view"
            }
            print(f"\nAssigning appropriate permissions to Role {role_3[0]} ({role_3[1]}):")
            for p in perms:
                action_part = p[1].replace("universal_assets.", "")
                if action_part in admin_allowed_actions:
                    exists = conn.execute(text("""
                        SELECT id FROM role_permissions
                        WHERE role_id = 3 AND permission_id = :pid
                    """), {"pid": p[0]}).fetchone()
                    if not exists:
                        conn.execute(text("""
                            INSERT INTO role_permissions (role_id, permission_id, created_at)
                            VALUES (3, :pid, NOW())
                        """), {"pid": p[0]})
                        print(f"  [+] Granted {p[1]} to Admin")
                    else:
                        print(f"  [=] Already has {p[1]}")
            conn.commit()

        # 4. Verification summary
        print("\n--- FINAL PERMISSION STATUS BY ROLE ---")
        summary = conn.execute(text("""
            SELECT r.id, r.name, COUNT(p.id) as perm_count
            FROM roles r
            LEFT JOIN role_permissions rp ON r.id = rp.role_id
            LEFT JOIN permissions p ON rp.permission_id = p.id AND p.module = 'universal_assets'
            WHERE r.id IN (1, 2, 3, 4)
            GROUP BY r.id, r.name
            ORDER BY r.id
        """)).fetchall()
        for row in summary:
            print(f"Role {row[0]} ({row[1]}): {row[2]} universal_assets permissions assigned.")

if __name__ == "__main__":
    grant_permissions()
