import sys
import os
sys.path.append(os.path.dirname(__file__))
from sqlalchemy import create_engine, text
from database import SQLALCHEMY_DATABASE_URL

TEST_DB_URL = "mysql+pymysql://root:password123@localhost:3306/ssms_db_test"

def simulate_legacy_db():
    engine = create_engine(TEST_DB_URL)
    with engine.connect() as conn:
        print("Simulating legacy Hostinger database...")
        # Drop alembic table
        conn.execute(text("SET FOREIGN_KEY_CHECKS=0;"))
        conn.execute(text("DROP TABLE IF EXISTS alembic_version;"))
        # Drop new tables
        conn.execute(text("DROP TABLE IF EXISTS company_users;"))
        conn.execute(text("DROP TABLE IF EXISTS companies;"))
        
        # Drop new columns (ignoring foreign key checks temporarily)
        conn.execute(text("SET FOREIGN_KEY_CHECKS=0;"))
        
        tables = [
            'users', 'company_profile', 'employees', 'attendances', 
            'wage_records', 'payrolls', 'products', 'product_types', 
            'product_entries', 'inventory_ledger', 'raw_material_purchases', 
            'clients', 'vendors', 'invoices', 'invoice_items', 
            'accounts', 'transactions', 'app_configurations', 
            'ratio_configs', 'unit_configs'
        ]
        
        for table in tables:
            try:
                conn.execute(text(f"ALTER TABLE {table} DROP COLUMN company_id;"))
                print(f"Dropped company_id from {table}")
            except Exception as e:
                pass
            try:
                conn.execute(text(f"ALTER TABLE {table} DROP COLUMN offline_id;"))
                print(f"Dropped offline_id from {table}")
            except Exception as e:
                pass
                
        conn.execute(text("SET FOREIGN_KEY_CHECKS=1;"))
        conn.commit()
        print("Simulation complete. Database now matches legacy schema.")

if __name__ == "__main__":
    simulate_legacy_db()

