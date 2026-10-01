import sqlite3

try:
    conn = sqlite3.connect('sql_app.db')
    cursor = conn.cursor()
    
    # 1. Update products table
    cursor.execute("PRAGMA table_info(products)")
    prod_cols = [col[1] for col in cursor.fetchall()]
    if 'conversion_factor' not in prod_cols:
        print("Adding conversion_factor to products...")
        cursor.execute("ALTER TABLE products ADD COLUMN conversion_factor FLOAT DEFAULT 1.0")
        conn.commit()

    # 2. Update product_entries table
    cursor.execute("PRAGMA table_info(product_entries)")
    entry_cols = [col[1] for col in cursor.fetchall()]
    if 'quantity_entered' not in entry_cols:
        print("Adding quantity_entered and unit_type to product_entries...")
        cursor.execute("ALTER TABLE product_entries ADD COLUMN quantity_entered FLOAT")
        cursor.execute("ALTER TABLE product_entries ADD COLUMN unit_type VARCHAR DEFAULT 'Primary'")
        conn.commit()
    
    # 3. Handle data migration: populate quantity_entered from quantity_primary_produced for old records
    cursor.execute("UPDATE product_entries SET quantity_entered = quantity_primary_produced WHERE quantity_entered IS NULL")
    conn.commit()
    
    conn.close()
    print("Database Migration for Multi-Unit Support completed.")
except Exception as e:
    print(f"Migration error: {e}")
