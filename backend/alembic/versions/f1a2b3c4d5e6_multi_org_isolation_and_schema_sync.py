"""multi_org_isolation_and_schema_sync

Revision ID: f1a2b3c4d5e6
Revises: e2f3a4b5c6d7
Create Date: 2026-12-30 13:15:00.000000

Non-destructive Phase 2 multi-organisation hardening & index sync:
- Backfills companies.organisation_id = companies.organization_id where NULL so
  legacy/modern dual-column readers stay consistent without dropping any column.
- Adds composite (company_id, created_at) / tenant indexes where missing.
"""
from alembic import op
import sqlalchemy as sa
from sqlalchemy.engine.reflection import Inspector


revision = "f1a2b3c4d5e6"
down_revision = "e2f3a4b5c6d7"
branch_labels = None
depends_on = None


def upgrade():
    conn = op.get_bind()
    inspector = Inspector.from_engine(conn)
    existing_tables = set(inspector.get_table_names())

    if "companies" in existing_tables:
        cols = {c["name"] for c in inspector.get_columns("companies")}
        if "organization_id" in cols and "organisation_id" in cols:
            conn.execute(
                sa.text(
                    "UPDATE companies SET organisation_id = organization_id "
                    "WHERE organisation_id IS NULL AND organization_id IS NOT NULL"
                )
            )
            conn.execute(
                sa.text(
                    "UPDATE companies SET organization_id = organisation_id "
                    "WHERE organization_id IS NULL AND organisation_id IS NOT NULL"
                )
            )

    # Non-destructive tenant composite indexes for multi-org shared-DB query isolation
    index_specs = [
        ("transactions", "idx_transactions_company_id_date", ["company_id", "txn_date"]),
        ("attendances", "idx_attendances_company_id_emp", ["company_id", "employee_id"]),
        ("audit_logs", "idx_audit_logs_org_company", ["organisation_id", "company_id"]),
        ("in_app_notifications", "idx_inapp_notif_org_company", ["organisation_id", "company_id"]),
    ]
    for tbl, idx_name, idx_cols in index_specs:
        if tbl not in existing_tables:
            continue
        existing_idx = {ix["name"] for ix in inspector.get_indexes(tbl)}
        tbl_cols = {c["name"] for c in inspector.get_columns(tbl)}
        if idx_name not in existing_idx and all(c in tbl_cols for c in idx_cols):
            op.create_index(idx_name, tbl, idx_cols)


def downgrade():
    conn = op.get_bind()
    inspector = Inspector.from_engine(conn)
    existing_tables = set(inspector.get_table_names())
    for tbl, idx_name in [
        ("transactions", "idx_transactions_company_id_date"),
        ("attendances", "idx_attendances_company_id_emp"),
        ("audit_logs", "idx_audit_logs_org_company"),
        ("in_app_notifications", "idx_inapp_notif_org_company"),
    ]:
        if tbl in existing_tables:
            existing_idx = {ix["name"] for ix in inspector.get_indexes(tbl)}
            if idx_name in existing_idx:
                op.drop_index(idx_name, table_name=tbl)
