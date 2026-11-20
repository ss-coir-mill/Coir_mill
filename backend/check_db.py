import sqlite3
for row in sqlite3.connect('sql_app.db').execute("SELECT name FROM sqlite_master WHERE type='table'"):
    print(row[0])

