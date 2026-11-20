import sqlite3
import os

def migrate():
    db_path = 'backend/sql_app.db'
    if not os.path.exists(db_path):
        # Maybe we are already in backend dir?
        if os.path.exists('sql_app.db'):
            db_path = 'sql_app.db'
        else:
            print("Could not find sql_app.db")
            return

    print(f"Migrating {db_path}...")
    conn = sqlite3.connect(db_path)
    cursor = conn.cursor()
    
    # Add columns to vendors
    try:
        cursor.execute("ALTER TABLE vendors ADD COLUMN bank_accounts TEXT")
        print("Added bank_accounts to vendors")
    except sqlite3.OperationalError:
        print("Column bank_accounts already exists in vendors")
        
    try:
        cursor.execute("ALTER TABLE vendors ADD COLUMN upi_ids TEXT")
        print("Added upi_ids to vendors")
    except sqlite3.OperationalError:
        print("Column upi_ids already exists in vendors")
        
    # Add columns to clients
    try:
        cursor.execute("ALTER TABLE clients ADD COLUMN bank_accounts TEXT")
        print("Added bank_accounts to clients")
    except sqlite3.OperationalError:
        print("Column bank_accounts already exists in clients")
        
    try:
        cursor.execute("ALTER TABLE clients ADD COLUMN upi_ids TEXT")
        print("Added upi_ids to clients")
    except sqlite3.OperationalError:
        print("Column upi_ids already exists in clients")
        
    conn.commit()
    conn.close()
    print("Migration completed.")

if __name__ == "__main__":
    migrate()
