"""schema integrity and unique constraints

Revision ID: e4c82b19f071
Revises: d3b19b35e35f
Create Date: 2026-10-21 23:25:00.000000

"""
from alembic import op
import sqlalchemy as sa

# revision identifiers, used by Alembic.
revision = 'e4c82b19f071'
down_revision = 'd3b19b35e35f'
branch_labels = None
depends_on = None

def _get_existing_constraints(conn, table_name):
    insp = sa.inspect(conn)
    fks = {fk['name'] for fk in insp.get_foreign_keys(table_name) if fk.get('name')}
    uqs = {uq['name'] for uq in insp.get_unique_constraints(table_name) if uq.get('name')}
    return fks, uqs

def upgrade():
    conn = op.get_bind()
    
    # Helper to check before adding FK
    def add_fk(name, source, target, local, remote):
        fks, _ = _get_existing_constraints(conn, source)
        if name not in fks:
            op.create_foreign_key(name, source, target, local, remote, ondelete='RESTRICT')

    # Helper to check before adding UQ
    def add_uq(name, table, cols):
        _, uqs = _get_existing_constraints(conn, table)
        if name not in uqs:
            op.create_unique_constraint(name, table, cols)

    # 1. Foreign Keys
    add_fk('fk_asset_docs_asset', 'asset_documents', 'assets', ['asset_id'], ['id'])
    add_fk('fk_asset_exp_asset', 'asset_expenses', 'assets', ['asset_id'], ['id'])
    add_fk('fk_asset_exp_parts_exp', 'asset_expense_parts', 'asset_expenses', ['expense_id'], ['id'])
    add_fk('fk_asset_maint_asset', 'asset_maintenance', 'assets', ['asset_id'], ['id'])
    add_fk('fk_asset_maint_parts_maint', 'asset_maintenance_parts', 'asset_maintenance', ['maintenance_id'], ['id'])
    add_fk('fk_vehicle_docs_vehicle', 'vehicle_documents', 'vehicles', ['vehicle_id'], ['id'])
    add_fk('fk_vehicle_maint_vehicle', 'vehicle_maintenance_records', 'vehicles', ['vehicle_id'], ['id'])
    add_fk('fk_vehicle_maint_part_rec', 'vehicle_maintenance_particulars', 'vehicle_maintenance_records', ['maintenance_id'], ['id'])
    add_fk('fk_factory_maint_asset', 'factory_maintenance_records', 'factory_assets', ['factory_asset_id'], ['id'])
    add_fk('fk_factory_maint_part_rec', 'factory_maintenance_particulars', 'factory_maintenance_records', ['record_id'], ['id'])
    add_fk('fk_expense_att_expense', 'expense_attachments', 'expenses', ['expense_id'], ['id'])

    # 2. Unique Constraints for Membership & RBAC
    add_uq('uq_company_users_comp_user', 'company_users', ['company_id', 'user_id'])
    add_uq('uq_ucp_comp_user_perm', 'user_company_permissions', ['company_id', 'user_id', 'permission_id'])

    # 3. Unique Constraints on (company_id, offline_id) for Sync Idempotency
    add_uq('uq_gst_invoices_comp_offline', 'gst_invoices', ['company_id', 'offline_id'])
    add_uq('uq_invoices_comp_offline', 'invoices', ['company_id', 'offline_id'])
    add_uq('uq_transactions_comp_offline', 'transactions', ['company_id', 'offline_id'])
    add_uq('uq_rmp_comp_offline', 'raw_material_purchases', ['company_id', 'offline_id'])
    add_uq('uq_pe_comp_offline', 'product_entries', ['company_id', 'offline_id'])
    add_uq('uq_vendors_comp_offline', 'vendors', ['company_id', 'offline_id'])
    add_uq('uq_vd_comp_offline', 'vehicle_documents', ['company_id', 'offline_id'])
    add_uq('uq_accounts_comp_offline', 'accounts', ['company_id', 'offline_id'])
    add_uq('uq_attendances_comp_offline', 'attendances', ['company_id', 'offline_id'])
    add_uq('uq_employees_comp_offline', 'employees', ['company_id', 'offline_id'])
    add_uq('uq_il_comp_offline', 'inventory_ledger', ['company_id', 'offline_id'])

def downgrade():
    conn = op.get_bind()

    def drop_uq(name, table):
        _, uqs = _get_existing_constraints(conn, table)
        if name in uqs:
            op.drop_constraint(name, table, type_='unique')

    def drop_fk(name, table):
        fks, _ = _get_existing_constraints(conn, table)
        if name in fks:
            op.drop_constraint(name, table, type_='foreignkey')

    # Drop Unique Constraints
    drop_uq('uq_il_comp_offline', 'inventory_ledger')
    drop_uq('uq_employees_comp_offline', 'employees')
    drop_uq('uq_attendances_comp_offline', 'attendances')
    drop_uq('uq_accounts_comp_offline', 'accounts')
    drop_uq('uq_vd_comp_offline', 'vehicle_documents')
    drop_uq('uq_vendors_comp_offline', 'vendors')
    drop_uq('uq_pe_comp_offline', 'product_entries')
    drop_uq('uq_rmp_comp_offline', 'raw_material_purchases')
    drop_uq('uq_transactions_comp_offline', 'transactions')
    drop_uq('uq_invoices_comp_offline', 'invoices')
    drop_uq('uq_gst_invoices_comp_offline', 'gst_invoices')
    drop_uq('uq_ucp_comp_user_perm', 'user_company_permissions')
    drop_uq('uq_company_users_comp_user', 'company_users')

    # Drop Foreign Keys
    drop_fk('fk_expense_att_expense', 'expense_attachments')
    drop_fk('fk_factory_maint_part_rec', 'factory_maintenance_particulars')
    drop_fk('fk_factory_maint_asset', 'factory_maintenance_records')
    drop_fk('fk_vehicle_maint_part_rec', 'vehicle_maintenance_particulars')
    drop_fk('fk_vehicle_maint_vehicle', 'vehicle_maintenance_records')
    drop_fk('fk_vehicle_docs_vehicle', 'vehicle_documents')
    drop_fk('fk_asset_maint_parts_maint', 'asset_maintenance_parts')
    drop_fk('fk_asset_maint_asset', 'asset_maintenance')
    drop_fk('fk_asset_exp_parts_exp', 'asset_expense_parts')
    drop_fk('fk_asset_exp_asset', 'asset_expenses')
    drop_fk('fk_asset_docs_asset', 'asset_documents')
