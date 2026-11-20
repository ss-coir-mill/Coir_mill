"""retire_obsolete_legacy_tables

Revision ID: c9d3e5f2a1b4
Revises: b8c4e2a1d7f0
Create Date: 2026-11-02 01:25:00.000000

"""
from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision = 'c9d3e5f2a1b4'
down_revision = 'b8c4e2a1d7f0'
branch_labels = None
depends_on = None

# Tables dropped in strict child-to-parent order
TABLES_TO_DROP = [
    # 1. Archive & mapping tables
    '_archive_role_companies',
    '_archive_user_company_permissions',
    'asset_legacy_mappings',

    # 2. Legacy Vehicle child tables first, then parents
    'vehicle_maintenance_documents',
    'vehicle_maintenance_particulars',
    'vehicle_documents',
    'vehicle_maintenance_records',
    'vehicles',

    # 3. Legacy Factory child tables first, then parents
    'factory_maintenance_particulars',
    'factory_maintenance_records',
    'factory_assets',

    # 4. Legacy pre-universal asset child tables first, then parents
    'asset_maintenance_particulars',
    'asset_maintenance_payments',
    'asset_maintenance_parts',
    'asset_expense_parts',
    'asset_expenses',
    'asset_maintenance_records',
    'asset_documents',
    'asset_maintenance',
    'assets',

    # 5. Legacy invoicing child tables first, then parents
    'invoice_items',
    'invoices',
    'clients'
]


def upgrade():
    conn = op.get_bind()
    insp = sa.inspect(conn)
    existing_tables = set(insp.get_table_names())

    for tbl in TABLES_TO_DROP:
        if tbl in existing_tables:
            # Verify 0 rows before dropping for absolute safety
            count = conn.execute(sa.text(f"SELECT COUNT(*) FROM `{tbl}`")).scalar()
            if count == 0:
                op.drop_table(tbl)
            else:
                raise RuntimeError(f"Safety Gate: Table '{tbl}' has {count} rows! Refusing to drop non-empty table.")


def downgrade():
    pass

