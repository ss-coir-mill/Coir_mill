import sqlite3

try:
    conn = sqlite3.connect('sql_app.db')
    cursor = conn.cursor()
    
    # Check if column exists
    cursor.execute("PRAGMA table_info(company_profile)")
    columns = [column[1] for column in cursor.fetchall()]
    
    if 'logo_filename' not in columns:
        print("Adding logo_filename column to company_profile table...")
        cursor.execute("ALTER TABLE company_profile ADD COLUMN logo_filename VARCHAR")
        conn.commit()
        print("Column added successfully.")
    else:
        print("Column already exists.")
        
    conn.close()
except Exception as e:
    print(f"Error: {e}")
