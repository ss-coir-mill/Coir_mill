import sqlite3

def migrate():
    conn = sqlite3.connect('sql_app.db')
    c = conn.cursor()
    try:
        c.execute("ALTER TABLE app_configurations ADD COLUMN extra_data VARCHAR")
        print("Successfully added extra_data column.")
    except Exception as e:
        print("Error or already added:", e)
    conn.commit()
    conn.close()

if __name__ == "__main__":
    migrate()
