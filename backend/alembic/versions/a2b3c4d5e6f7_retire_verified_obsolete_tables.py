"""retire_verified_obsolete_tables

Revision ID: a2b3c4d5e6f7
Revises: f1a2b3c4d5e6
Create Date: 2026-12-30 16:00:00.000000

Safely retires the 18 verified 0-row obsolete legacy tables after their ORM models
and SYNC_TABLES entries were detached (preventing Base.metadata.create_all from
recreating them). Preserves all 7 retained LEGACY parent/FK-referenced tables.
"""
from alembic import op
import sqlalchemy as sa


revision = "a2b3c4d5e6f7"
down_revision = "f1a2b3c4d5e6"
branch_labels = None
depends_on = None

# Ordered strictly child-to-parent so FKs never block clean drop with FOREIGN_KEY_CHECKS=1.
OBSOLETE_TABLES_TO_DROP = [
    "asset_legacy_mappings",
    "vehicle_maintenance_documents",
    "vehicle_maintenance_particulars",
    "vehicle_documents",
    "vehicle_maintenance_records",
    "factory_maintenance_particulars",
    "factory_maintenance_records",
    "factory_assets",
    "asset_maintenance_parts",
    "asset_expense_parts",
    "asset_expenses",
    "asset_documents",
    "asset_maintenance",
    "expense_attachments",
    "expense_cost_items",
    "expense_cost_fields",
    "expense_types",
    "spare_part_categories",
]


def upgrade():
    conn = op.get_bind()
    insp = sa.inspect(conn)
    existing_tables = set(insp.get_table_names())

    for tbl in OBSOLETE_TABLES_TO_DROP:
        if tbl in existing_tables:
            row_count = conn.execute(sa.text(f"SELECT COUNT(*) FROM `{tbl}`")).scalar()
            if row_count != 0:
                raise RuntimeError(
                    f"Safety Gate: Table '{tbl}' contains {row_count} rows! Refusing to drop non-empty table."
                )
            op.drop_table(tbl)


def downgrade():
    # Intentionally not recreating retired legacy tables.
    pass
