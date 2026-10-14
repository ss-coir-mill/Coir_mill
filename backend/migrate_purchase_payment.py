import os
from sqlalchemy import text, inspect
from database import engine

def migrate():
    inspector = inspect(engine)
    existing = {col['name'] for col in inspector.get_columns('raw_material_purchases')}
    print('Current raw_material_purchases columns:', existing)

    cols_to_add = [
        ('paid_amount', 'FLOAT DEFAULT 0.0'),
        ('discount', 'FLOAT DEFAULT 0.0'),
        ('payment_status', "VARCHAR(50) DEFAULT 'Unpaid'"),
        ('payment_date', 'VARCHAR(50) NULL'),
        ('payment_account', 'VARCHAR(255) NULL')
    ]

    with engine.begin() as conn:
        for col_name, col_type in cols_to_add:
            if col_name not in existing:
                print(f'Adding {col_name} to raw_material_purchases...')
                conn.execute(text(f'ALTER TABLE raw_material_purchases ADD COLUMN {col_name} {col_type}'))
                print(f'Added {col_name}')
            else:
                print(f'{col_name} already exists in raw_material_purchases')

    # Also check invoices table for payment_account
    existing_invoices = {col['name'] for col in inspector.get_columns('invoices')}
    invoice_cols = [
        ('paid_amount', 'FLOAT DEFAULT 0.0'),
        ('discount', 'FLOAT DEFAULT 0.0'),
        ('payment_status', "VARCHAR(50) DEFAULT 'Unpaid'"),
        ('payment_date', 'VARCHAR(50) NULL'),
        ('payment_account', 'VARCHAR(255) NULL')
    ]
    with engine.begin() as conn:
        for col_name, col_type in invoice_cols:
            if col_name not in existing_invoices:
                print(f'Adding {col_name} to invoices...')
                conn.execute(text(f'ALTER TABLE invoices ADD COLUMN {col_name} {col_type}'))
                print(f'Added {col_name}')
            else:
                print(f'{col_name} already exists in invoices')

    inspector = inspect(engine)
    print('Final raw_material_purchases columns:', [col['name'] for col in inspector.get_columns('raw_material_purchases')])
    print('Final invoices columns:', [col['name'] for col in inspector.get_columns('invoices')])

if __name__ == '__main__':
    migrate()
