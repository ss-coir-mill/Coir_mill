import sqlite3
import os

# Define the database path
db_path = "backend/sql_app.db"

def migrate():
    if not os.path.exists(db_path):
        # Try finding it in the current directory if running from backend/
        if os.path.exists("sql_app.db"):
            db_path_local = "sql_app.db"
        else:
            print("Database not found.")
            return
    else:
        db_path_local = db_path

    conn = sqlite3.connect(db_path_local)
    cursor = conn.cursor()

    print(f"Starting migration on {db_path_local}...")

    # 1. Add 'type_id' to 'products' table
    try:
        cursor.execute("ALTER TABLE products ADD COLUMN type_id INTEGER REFERENCES product_types(id)")
        print("Successfully added 'type_id' to 'products' table.")
    except sqlite3.OperationalError as e:
        if "duplicate column name" in str(e).lower():
            print("'type_id' already exists in 'products' table.")
        else:
            print(f"Error adding 'type_id' to 'products': {e}")

    # 2. Add 'product_id' to 'raw_material_purchases' table
    try:
        cursor.execute("ALTER TABLE raw_material_purchases ADD COLUMN product_id INTEGER REFERENCES products(id)")
        print("Successfully added 'product_id' to 'raw_material_purchases' table.")
    except sqlite3.OperationalError as e:
        if "duplicate column name" in str(e).lower():
            print("'product_id' already exists in 'raw_material_purchases' table.")
        else:
            print(f"Error adding 'product_id' to 'raw_material_purchases': {e}")

    # 3. Add 'product_id' and 'raw_material_product_id' to 'ratio_configs' table
    try:
        cursor.execute("ALTER TABLE ratio_configs ADD COLUMN product_id INTEGER REFERENCES products(id)")
        print("Successfully added 'product_id' to 'ratio_configs' table.")
    except sqlite3.OperationalError as e:
        if "duplicate column name" in str(e).lower():
            print("'product_id' already exists in 'ratio_configs' table.")
        else:
            print(f"Error adding 'product_id' to 'ratio_configs': {e}")

    try:
        cursor.execute("ALTER TABLE ratio_configs ADD COLUMN raw_material_product_id INTEGER REFERENCES products(id)")
        print("Successfully added 'raw_material_product_id' to 'ratio_configs' table.")
    except sqlite3.OperationalError as e:
        if "duplicate column name" in str(e).lower():
            print("'raw_material_product_id' already exists in 'ratio_configs' table.")
        else:
            print(f"Error adding 'raw_material_product_id' to 'ratio_configs': {e}")

    conn.commit()
    conn.close()
    print("Migration completed.")

if __name__ == "__main__":
    migrate()
