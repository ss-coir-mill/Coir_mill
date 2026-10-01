import sqlite3
import os

def migrate():
    db_path = 'backend/sql_app.db'
    if not os.path.exists(db_path):
        if os.path.exists('sql_app.db'):
            db_path = 'sql_app.db'
        else:
            print("Could not find sql_app.db")
            return

    print(f"Migrating {db_path}...")
    conn = sqlite3.connect(db_path)
    cursor = conn.cursor()
    
    try:
        cursor.execute("ALTER TABLE invoice_items ADD COLUMN unit_type TEXT DEFAULT 'Primary'")
        print("Added unit_type to invoice_items")
    except sqlite3.OperationalError:
        print("Column unit_type already exists in invoice_items")
        
    conn.commit()
    conn.close()
    print("Migration completed.")

if __name__ == "__main__":
    migrate()
