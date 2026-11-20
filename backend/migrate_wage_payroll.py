import sqlite3
import os

db_path = "sql_app.db" if os.path.exists("sql_app.db") else "backend/sql_app.db"

def migrate():
    if not os.path.exists(db_path):
        print(f"Database {db_path} not found.")
        return

    conn = sqlite3.connect(db_path)
    cursor = conn.cursor()
    print(f"Running migration on {db_path}...")

    # 1. Create app_configurations table if not exists
    cursor.execute('''
        CREATE TABLE IF NOT EXISTS app_configurations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            category TEXT NOT NULL,
            name TEXT NOT NULL,
            status TEXT DEFAULT 'Active',
            sort_order INTEGER DEFAULT 0,
            description TEXT,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
            updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        )
    ''')

    # Seed default wage types
    for wt in ["Hourly", "Daily", "Monthly"]:
        cursor.execute("SELECT id FROM app_configurations WHERE category = 'Wage Type' AND name = ?", (wt,))
        if not cursor.fetchone():
            cursor.execute("INSERT INTO app_configurations (category, name, status) VALUES ('Wage Type', ?, 'Active')", (wt,))
            print(f"Seeded wage type: {wt}")

    # 2. Ensure wage_type and wage_rate in employees table
    emp_cols = [r[1] for r in cursor.execute("PRAGMA table_info(employees)").fetchall()]
    if "wage_type" not in emp_cols:
        cursor.execute("ALTER TABLE employees ADD COLUMN wage_type TEXT DEFAULT 'Daily'")
        print("Added wage_type to employees")
    if "wage_rate" not in emp_cols:
        cursor.execute("ALTER TABLE employees ADD COLUMN wage_rate REAL DEFAULT 0.0")
        print("Added wage_rate to employees")

    # 3. Create payrolls table if not exists
    cursor.execute('''
        CREATE TABLE IF NOT EXISTS payrolls (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            employee_id INTEGER REFERENCES employees(id),
            from_date TEXT,
            to_date TEXT,
            create_date TEXT,
            wage_type TEXT,
            wage_rate REAL DEFAULT 0.0,
            payable_hours REAL DEFAULT 0.0,
            payable_days REAL DEFAULT 0.0,
            base_wage REAL DEFAULT 0.0,
            attendance_salary REAL DEFAULT 0.0,
            jobwork_salary REAL DEFAULT 0.0,
            gross_salary REAL DEFAULT 0.0,
            allowances REAL DEFAULT 0.0,
            deductions REAL DEFAULT 0.0,
            advance_received REAL DEFAULT 0.0,
            advance_deduction REAL DEFAULT 0.0,
            net_salary REAL DEFAULT 0.0,
            paid_amount REAL DEFAULT 0.0,
            balance REAL DEFAULT 0.0,
            status TEXT DEFAULT 'Unpaid'
        )
    ''')

    # 4. Ensure payroll_id in wage_records
    wage_cols = [r[1] for r in cursor.execute("PRAGMA table_info(wage_records)").fetchall()]
    if "payroll_id" not in wage_cols:
        cursor.execute("ALTER TABLE wage_records ADD COLUMN payroll_id INTEGER DEFAULT 0")
        print("Added payroll_id to wage_records")

    conn.commit()
    conn.close()
    print("Migration completed successfully.")

if __name__ == "__main__":
    migrate()
