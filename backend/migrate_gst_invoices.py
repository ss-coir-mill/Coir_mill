import os
from sqlalchemy import text, inspect
from database import engine

def migrate():
    inspector = inspect(engine)
    
    # 1. gst_invoices
    if 'gst_invoices' in inspector.get_table_names():
        existing_gst = {col['name'] for col in inspector.get_columns('gst_invoices')}
        print('Current gst_invoices columns:', existing_gst)
        
        gst_cols = [
            ('payment_account', 'VARCHAR(255) NULL'),
            ('payment_account_type', 'VARCHAR(100) NULL'),
            ('payment_account_id', 'INT NULL'),
            ('payment_method', 'VARCHAR(100) NULL'),
            ('paid_amount', 'FLOAT DEFAULT 0.0'),
            ('balance_amount', 'FLOAT DEFAULT 0.0'),
            ('status', "VARCHAR(50) DEFAULT 'Draft'"),
            ('due_date', 'VARCHAR(50) NULL'),
            ('place_of_supply', 'VARCHAR(255) NULL'),
            ('reverse_charge', 'INT DEFAULT 0'),
            ('irn', 'VARCHAR(255) NULL'),
            ('ack_no', 'VARCHAR(255) NULL'),
            ('ack_date', 'VARCHAR(50) NULL'),
            ('qr_code', 'TEXT NULL'),
            ('e_way_bill_no', 'VARCHAR(255) NULL'),
            ('ship_name', 'VARCHAR(255) NULL'),
            ('ship_address', 'TEXT NULL'),
            ('ship_gstin', 'VARCHAR(50) NULL'),
            ('ship_state', 'VARCHAR(100) NULL'),
            ('ship_state_code', 'VARCHAR(10) NULL'),
            ('ship_contact', 'VARCHAR(100) NULL'),
            ('ship_phone', 'VARCHAR(50) NULL'),
            ('transport_mode', 'VARCHAR(50) NULL'),
            ('delivery_date', 'VARCHAR(50) NULL'),
            ('payment_terms', 'VARCHAR(255) NULL'),
            ('payment_due_date', 'VARCHAR(50) NULL'),
            ('declaration', 'TEXT NULL'),
            ('offline_id', 'VARCHAR(100) NULL'),
            ('is_dirty', 'INT DEFAULT 0'),
        ]
        
        with engine.begin() as conn:
            for col_name, col_type in gst_cols:
                if col_name not in existing_gst:
                    print(f'Adding {col_name} to gst_invoices...')
                    conn.execute(text(f'ALTER TABLE gst_invoices ADD COLUMN {col_name} {col_type}'))
                    print(f'Added {col_name}')
                else:
                    print(f'{col_name} already exists in gst_invoices')
    else:
        print('gst_invoices table does not exist in MySQL!')

    # 2. gst_invoice_items
    if 'gst_invoice_items' in inspector.get_table_names():
        existing_items = {col['name'] for col in inspector.get_columns('gst_invoice_items')}
        print('Current gst_invoice_items columns:', existing_items)
        
        item_cols = [
            ('unit', 'VARCHAR(50) NULL'),
            ('discount', 'FLOAT DEFAULT 0.0'),
            ('taxable_amount', 'FLOAT DEFAULT 0.0'),
            ('cgst_rate', 'FLOAT DEFAULT 0.0'),
            ('cgst_amount', 'FLOAT DEFAULT 0.0'),
            ('sgst_rate', 'FLOAT DEFAULT 0.0'),
            ('sgst_amount', 'FLOAT DEFAULT 0.0'),
            ('igst_rate', 'FLOAT DEFAULT 0.0'),
            ('igst_amount', 'FLOAT DEFAULT 0.0'),
            ('item_total', 'FLOAT DEFAULT 0.0'),
            ('unit_type', 'VARCHAR(50) NULL'),
            ('secondary_quantity', 'VARCHAR(50) NULL'),
            ('secondary_unit', 'VARCHAR(50) NULL'),
            ('offline_id', 'VARCHAR(100) NULL'),
            ('is_dirty', 'INT DEFAULT 0'),
        ]
        
        with engine.begin() as conn:
            for col_name, col_type in item_cols:
                if col_name not in existing_items:
                    print(f'Adding {col_name} to gst_invoice_items...')
                    conn.execute(text(f'ALTER TABLE gst_invoice_items ADD COLUMN {col_name} {col_type}'))
                    print(f'Added {col_name}')
                else:
                    print(f'{col_name} already exists in gst_invoice_items')
    else:
        print('gst_invoice_items table does not exist in MySQL!')

    print('GST Invoices migration finished successfully!')

if __name__ == '__main__':
    migrate()
