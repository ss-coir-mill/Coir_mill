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
    
    # Add columns to ratio_configs
    cols = [
        ("fg_qty", "REAL DEFAULT 1.0"),
        ("fg_unit_type", "TEXT DEFAULT 'Primary'"),
        ("rm_qty", "REAL DEFAULT 1.0"),
        ("rm_unit_type", "TEXT DEFAULT 'Primary'")
    ]
    
    for col_name, col_type in cols:
        try:
            cursor.execute(f"ALTER TABLE ratio_configs ADD COLUMN {col_name} {col_type}")
            print(f"Added {col_name} to ratio_configs")
        except sqlite3.OperationalError:
            print(f"Column {col_name} already exists in ratio_configs")
        
    conn.commit()
    conn.close()
    print("Migration completed.")

if __name__ == "__main__":
    migrate()
