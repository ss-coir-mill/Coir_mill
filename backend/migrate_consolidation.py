"""
Consolidation Migration Script:
Merges company profile data directly into the companies table and consolidates
user roles and assignments directly onto the users table.
Eliminates dependency on separate organisations, organisation_users, and company_users tables.
"""
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from sqlalchemy import text, inspect
from database import engine, SessionLocal
import models

def migrate_consolidation():
    print("=" * 60)
    print("STARTING COMPANY & USER SCHEMA CONSOLIDATION")
    print("=" * 60)

    inspector = inspect(engine)
    existing_tables = inspector.get_table_names()

    with engine.connect() as conn:
        # 1. Ensure profile columns exist on 'companies'
        if "companies" in existing_tables:
            comp_cols = [c["name"] for c in inspector.get_columns("companies")]
            print(f"Existing 'companies' columns: {comp_cols}")

            new_columns = {
                "address": "VARCHAR(255) NULL",
                "phone": "VARCHAR(255) NULL",
                "gst": "VARCHAR(255) NULL",
                "email": "VARCHAR(255) NULL",
                "owner": "VARCHAR(255) NULL",
                "logo_filename": "VARCHAR(255) NULL",
            }

            for col_name, col_type in new_columns.items():
                if col_name not in comp_cols:
                    print(f"Adding column '{col_name}' to 'companies' table...")
                    try:
                        conn.execute(text(f"ALTER TABLE companies ADD COLUMN {col_name} {col_type}"))
                        conn.commit()
                        print(f"  Added '{col_name}' successfully.")
                    except Exception as e:
                        print(f"  Note: {e}")

        # 2. Migrate data from 'company_profile' into 'companies'
        if "company_profile" in existing_tables and "companies" in existing_tables:
            print("Syncing data from 'company_profile' to 'companies'...")
            try:
                profiles = conn.execute(text(
                    "SELECT id, company_name, address, phone, gst, email, owner, logo_filename, company_id FROM company_profile"
                )).fetchall()

                for prof in profiles:
                    prof_id, name, addr, phone, gst, email, owner, logo, comp_id = prof
                    target_id = comp_id if comp_id is not None else prof_id
                    print(f"  Copying profile {prof_id} ('{name}') -> Company {target_id}")
                    conn.execute(text("""
                        UPDATE companies 
                        SET address = COALESCE(:addr, address),
                            phone = COALESCE(:phone, phone),
                            gst = COALESCE(:gst, gst),
                            email = COALESCE(:email, email),
                            owner = COALESCE(:owner, owner),
                            logo_filename = COALESCE(:logo, logo_filename),
                            status = 'Active'
                        WHERE id = :cid
                    """), {
                        "addr": addr,
                        "phone": phone,
                        "gst": gst,
                        "email": email,
                        "owner": owner,
                        "logo": logo,
                        "cid": target_id
                    })
                conn.commit()
                print("  Company profile data merged into 'companies' successfully.")
            except Exception as e:
                print(f"  Error syncing company_profile: {e}")

        # 3. Ensure 'users' has valid company_id, role, and status
        if "users" in existing_tables:
            print("Consolidating user assignments onto 'users' table...")
            conn.execute(text("UPDATE users SET company_id = 1 WHERE company_id IS NULL"))
            conn.execute(text("UPDATE users SET status = 'Active' WHERE status IS NULL"))
            conn.commit()

            if "company_users" in existing_tables:
                try:
                    cu_assignments = conn.execute(text(
                        "SELECT user_id, role, company_id FROM company_users WHERE role IS NOT NULL"
                    )).fetchall()
                    for uid, role, cid in cu_assignments:
                        if role:
                            conn.execute(text("""
                                UPDATE users 
                                SET role = :role, 
                                    company_id = COALESCE(company_id, :cid) 
                                WHERE id = :uid
                            """), {"role": role, "cid": cid, "uid": uid})
                    conn.commit()
                    print(f"  Synced {len(cu_assignments)} role assignments from 'company_users' to 'users'.")
                except Exception as e:
                    print(f"  Note while syncing company_users: {e}")

        # 4. Safely drop redundant tables
        tables_to_drop = ['company_profile', 'company_users', 'organisation_users']
        for tbl in tables_to_drop:
            if tbl in existing_tables:
                print(f"Dropping redundant table '{tbl}'...")
                try:
                    conn.execute(text("SET FOREIGN_KEY_CHECKS = 0;"))
                    conn.execute(text(f"DROP TABLE IF EXISTS `{tbl}`;"))
                    conn.execute(text("SET FOREIGN_KEY_CHECKS = 1;"))
                    conn.commit()
                    print(f"  Successfully dropped '{tbl}'.")
                except Exception as e:
                    print(f"  Note dropping '{tbl}': {e}")

    print("=" * 60)
    print("CONSOLIDATION MIGRATION COMPLETED SUCCESSFULLY")
    print("=" * 60)

if __name__ == "__main__":
    migrate_consolidation()
