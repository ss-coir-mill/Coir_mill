import sqlite3

conn = sqlite3.connect('database.db')
cursor = conn.cursor()

# Make sure table exists
cursor.execute("SELECT name FROM sqlite_master WHERE type='table' AND name='company_profiles'")
if cursor.fetchone():
    cursor.execute("UPDATE company_profiles SET company_name='SS Coir Mills'")
    conn.commit()
    print("Database name updated locally!")
else:
    print("No profiles table yet.")

conn.close()
