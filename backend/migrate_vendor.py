import sqlite3
import os

db_path = 'sql_app.db'

if os.path.exists(db_path):
    conn = sqlite3.connect(db_path)
    cursor = conn.cursor()
    
    # 1. Create Vendors table (in case create_all didn't trigger correctly or for reference)
    cursor.execute("""
    CREATE TABLE IF NOT EXISTS vendors (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        contact_person TEXT,
        phone TEXT,
        address TEXT
    )
    """)
    print("Table vendors ensured.")
    
    try:
        # 2. Add price_per_unit column
        cursor.execute("ALTER TABLE raw_material_purchases ADD COLUMN price_per_unit FLOAT DEFAULT 0.0")
        print("Column price_per_unit added.")
    except sqlite3.OperationalError:
        print("Column price_per_unit already exists.")
        
    try:
        # 3. Add vendor_id column
        cursor.execute("ALTER TABLE raw_material_purchases ADD COLUMN vendor_id INTEGER")
        print("Column vendor_id added.")
    except sqlite3.OperationalError:
        print("Column vendor_id already exists.")
        
    conn.commit()
    conn.close()
    print("Migration completed.")
else:
    print("Database file not found.")
