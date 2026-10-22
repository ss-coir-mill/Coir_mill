"""
Database Migration: Add Organization Profile fields and User Credentials fields.
Idempotent and safe to run multiple times.
"""
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from sqlalchemy import text, inspect
from database import engine

def migrate():
    print("=" * 60)
    print("STARTING MIGRATION: ORGANISATIONS & CREDENTIALS")
    print("=" * 60)

    inspector = inspect(engine)
    existing_tables = inspector.get_table_names()

    with engine.connect() as conn:
        # 1. Update 'organisations' table
        if "organisations" in existing_tables:
            org_cols = [c["name"] for c in inspector.get_columns("organisations")]
            new_org_cols = {
                "logo_filename": "VARCHAR(255) NULL",
                "founder_name": "VARCHAR(255) NULL",
                "description": "TEXT NULL",
                "phone": "VARCHAR(50) NULL",
                "email": "VARCHAR(255) NULL",
                "address": "TEXT NULL",
            }
            for col, col_type in new_org_cols.items():
                if col not in org_cols:
                    print(f"Adding column '{col}' to 'organisations'...")
                    try:
                        conn.execute(text(f"ALTER TABLE organisations ADD COLUMN {col} {col_type}"))
                        conn.commit()
                        print(f"  Added '{col}'.")
                    except Exception as e:
                        print(f"  Note: {e}")
            
            # Seed default founder name if empty
            try:
                conn.execute(text("""
                    UPDATE organisations 
                    SET founder_name = 'Saravanan',
                        phone = '7550370400',
                        email = 'saravanan.ng@gmail.com',
                        description = 'SS Coir Group of Companies'
                    WHERE (founder_name IS NULL OR founder_name = '') AND id = 1
                """))
                conn.commit()
            except Exception as e:
                print(f"  Note updating organisation default: {e}")

        # 2. Update 'users' table
        if "users" in existing_tables:
            user_cols = [c["name"] for c in inspector.get_columns("users")]
            new_user_cols = {
                "name": "VARCHAR(255) NULL",
                "relevant_account_id": "INT NULL",
                "updated_at": "DATETIME NULL",
            }
            for col, col_type in new_user_cols.items():
                if col not in user_cols:
                    print(f"Adding column '{col}' to 'users'...")
                    try:
                        conn.execute(text(f"ALTER TABLE users ADD COLUMN {col} {col_type}"))
                        conn.commit()
                        print(f"  Added '{col}'.")
                    except Exception as e:
                        print(f"  Note: {e}")

            # Populate name with default or capitalized username if empty
            try:
                conn.execute(text("UPDATE users SET name = username WHERE name IS NULL OR name = ''"))
                conn.execute(text("UPDATE users SET name = 'Saravanan Ganesan' WHERE username = 'Saravanan'"))
                conn.execute(text("UPDATE users SET name = 'System Administrator' WHERE username = 'admin'"))
                conn.execute(text("UPDATE users SET name = 'Kuppusamy' WHERE username = 'kuppusammy'"))
                conn.execute(text("UPDATE users SET name = 'Kavin Kumar' WHERE username = 'Kavin'"))
                conn.commit()
                print("  Populated default user display names.")
            except Exception as e:
                print(f"  Note updating user names: {e}")

        # 3. Update 'vehicles' table
        if "vehicles" in existing_tables:
            veh_cols = [c["name"] for c in inspector.get_columns("vehicles")]
            new_veh_cols = {
                "assigned_driver_id": "INT NULL",
                "fuel_type": "VARCHAR(255) NULL",
                "status": "VARCHAR(255) DEFAULT 'Active'",
            }
            for col, col_type in new_veh_cols.items():
                if col not in veh_cols:
                    print(f"Adding column '{col}' to 'vehicles'...")
                    try:
                        conn.execute(text(f"ALTER TABLE vehicles ADD COLUMN {col} {col_type}"))
                        conn.commit()
                        print(f"  Added '{col}'.")
                    except Exception as e:
                        print(f"  Note: {e}")

    print("=" * 60)
    print("MIGRATION COMPLETED SUCCESSFULLY")
    print("=" * 60)

if __name__ == "__main__":
    migrate()
