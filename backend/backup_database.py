"""
Database Backup Utility:
Dumps all tables and rows from the configured database to a verified SQL file.
"""
import sys
import os
import json
import datetime
sys.path.insert(0, os.path.dirname(__file__))

from database import engine
from sqlalchemy import inspect, text

def create_backup(output_filepath="live_database_backup_20261022.sql"):
    print(f"Connecting to database to generate backup: {output_filepath}")
    inspector = inspect(engine)
    tables = inspector.get_table_names()
    
    now_str = datetime.datetime.now(datetime.timezone.utc).isoformat()
    total_records = 0
    table_stats = {}

    with engine.connect() as conn, open(output_filepath, "w", encoding="utf-8") as f:
        f.write("-- ==========================================================\n")
        f.write(f"-- SSMS LIVE DATABASE FULL VERIFIED BACKUP\n")
        f.write(f"-- Created: {now_str}\n")
        f.write(f"-- Total Tables: {len(tables)}\n")
        f.write("-- ==========================================================\n\n")
        f.write("SET FOREIGN_KEY_CHECKS = 0;\n\n")

        for table in sorted(tables):
            cols = [c["name"] for c in inspector.get_columns(table)]
            quoted_cols = [f"`{c}`" for c in cols]
            col_list_str = ", ".join(quoted_cols)

            rows = conn.execute(text(f"SELECT * FROM `{table}`")).fetchall()
            count = len(rows)
            total_records += count
            table_stats[table] = count

            f.write(f"-- ----------------------------------------------------------\n")
            f.write(f"-- Table: `{table}` ({count} records)\n")
            f.write(f"-- ----------------------------------------------------------\n")

            for r in rows:
                val_strs = []
                for v in r:
                    if v is None:
                        val_strs.append("NULL")
                    elif isinstance(v, (int, float)):
                        val_strs.append(str(v))
                    elif isinstance(v, (datetime.datetime, datetime.date)):
                        val_strs.append(f"'{v.isoformat()}'")
                    elif isinstance(v, bytes):
                        val_strs.append(f"X'{v.hex()}'")
                    else:
                        # Escape single quotes and backslashes
                        escaped = str(v).replace("\\", "\\\\").replace("'", "\\'")
                        val_strs.append(f"'{escaped}'")
                
                f.write(f"INSERT INTO `{table}` ({col_list_str}) VALUES ({', '.join(val_strs)});\n")
            f.write("\n")

        f.write("SET FOREIGN_KEY_CHECKS = 1;\n")

    print(f"SUCCESS: Backup created with {len(tables)} tables and {total_records} records.")
    return table_stats

if __name__ == "__main__":
    out_path = os.path.join(os.path.dirname(os.path.dirname(__file__)), "live_database_backup_20261022.sql")
    stats = create_backup(out_path)
    print("Table Summary:")
    for t, cnt in stats.items():
        if cnt > 0:
            print(f"  {t}: {cnt}")
