import sqlite3

def upgrade():
    conn = sqlite3.connect('sql_app.db')
    c = conn.cursor()
    try:
        c.execute("ALTER TABLE vendors ADD COLUMN gstin VARCHAR")
        c.execute("ALTER TABLE vendors ADD COLUMN state VARCHAR")
    except Exception as e:
        print("Vendor error:", e)
        
    try:
        c.execute("ALTER TABLE clients ADD COLUMN gstin VARCHAR")
        c.execute("ALTER TABLE clients ADD COLUMN state VARCHAR")
    except Exception as e:
        print("Client error:", e)
        
    conn.commit()
    conn.close()

if __name__ == "__main__":
    upgrade()
    print("Done")
