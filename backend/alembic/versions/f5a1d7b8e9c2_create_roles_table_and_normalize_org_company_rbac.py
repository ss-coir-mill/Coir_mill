"""create_roles_table_and_normalize_org_company_rbac

Revision ID: f5a1d7b8e9c2
Revises: e4c82b19f071
Create Date: 2026-10-22 00:30:00.000000

"""
from alembic import op
import sqlalchemy as sa
import datetime

# revision identifiers, used by Alembic.
revision = 'f5a1d7b8e9c2'
down_revision = 'e4c82b19f071'
branch_labels = None
depends_on = None

def _get_existing_metadata(conn, table_name):
    insp = sa.inspect(conn)
    cols = {c['name'] for c in insp.get_columns(table_name)}
    fks = {fk['name'] for fk in insp.get_foreign_keys(table_name) if fk.get('name')}
    uqs = {uq['name'] for uq in insp.get_unique_constraints(table_name) if uq.get('name')}
    idxs = {ix['name'] for ix in insp.get_indexes(table_name) if ix.get('name')}
    return cols, fks, uqs, idxs

def upgrade():
    conn = op.get_bind()
    insp = sa.inspect(conn)
    existing_tables = set(insp.get_table_names())

    def add_fk(name, source, target, local, remote, ondelete='RESTRICT'):
        _, fks, _, _ = _get_existing_metadata(conn, source)
        if name not in fks:
            op.create_foreign_key(name, source, target, local, remote, ondelete=ondelete)

    def add_uq(name, table, cols):
        _, _, uqs, _ = _get_existing_metadata(conn, table)
        if name not in uqs:
            op.create_unique_constraint(name, table, cols)

    # 1. Create `roles` table if not exists
    if 'roles' not in existing_tables:
        op.create_table(
            'roles',
            sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
            sa.Column('name', sa.String(100), nullable=False),
            sa.Column('code', sa.String(50), nullable=False),
            sa.Column('scope', sa.String(50), nullable=False, server_default='company'),
            sa.Column('organisation_id', sa.Integer(), nullable=True),
            sa.Column('company_id', sa.Integer(), nullable=True),
            sa.Column('description', sa.String(255), nullable=True),
            sa.Column('status', sa.String(50), nullable=False, server_default='Active'),
            sa.Column('is_system_role', sa.SmallInteger(), nullable=False, server_default='0'),
            sa.Column('created_at', sa.DateTime(), nullable=True),
            sa.Column('updated_at', sa.DateTime(), nullable=True)
        )
        op.create_index('ix_roles_code', 'roles', ['code'], unique=True)
        op.create_index('ix_roles_scope', 'roles', ['scope'], unique=False)
        add_fk('fk_roles_organisation', 'roles', 'organisations', ['organisation_id'], ['id'], ondelete='CASCADE')
        add_fk('fk_roles_company', 'roles', 'companies', ['company_id'], ['id'], ondelete='CASCADE')

    # 2. Seed standard roles
    now_str = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
    standard_roles = [
        (1, 'SuperAdmin', 'super_admin', 'system', 'Full unrestricted system administration access', 'Active', 1),
        (2, 'OrgAdmin', 'org_admin', 'organisation', 'Full administration access across an organisation and its companies', 'Active', 1),
        (3, 'CompanyAdmin', 'company_admin', 'company', 'Full administration access within an authorized company', 'Active', 1),
        (4, 'Admin', 'admin', 'company', 'Business administrator with management & operational privileges', 'Active', 1),
        (5, 'Manager', 'manager', 'company', 'Operational manager supervising production, assets, and inventory', 'Active', 1),
        (6, 'Accountant', 'accountant', 'company', 'Financial and tax accountant managing ledger, bills, and payroll', 'Active', 1),
        (7, 'SalesUser', 'sales_user', 'company', 'Sales, invoicing, and client billing staff', 'Active', 1),
        (8, 'PurchaseUser', 'purchase_user', 'company', 'Purchasing, vendor bills, and inward materials staff', 'Active', 1),
        (9, 'HRUser', 'hr_user', 'company', 'HR staff recording attendance, wages, and employee details', 'Active', 1),
        (10, 'Staff', 'staff', 'company', 'General operational mill worker / machinery operator', 'Active', 1),
        (11, 'ReadOnly', 'read_only', 'company', 'Auditor view-only access across business records', 'Active', 1),
        (12, 'User', 'user', 'company', 'Standard user with basic assigned profile access', 'Active', 1),
    ]

    for rid, rname, rcode, rscope, rdesc, rstatus, rsys in standard_roles:
        chk = conn.execute(sa.text("SELECT id FROM roles WHERE id = :rid OR code = :rcode"), {"rid": rid, "rcode": rcode}).fetchone()
        if not chk:
            conn.execute(sa.text("""
                INSERT INTO roles (id, name, code, scope, description, status, is_system_role, created_at, updated_at)
                VALUES (:rid, :rname, :rcode, :rscope, :rdesc, :rstatus, :rsys, :now, :now)
            """), {
                "rid": rid, "rname": rname, "rcode": rcode, "rscope": rscope,
                "rdesc": rdesc, "rstatus": rstatus, "rsys": rsys, "now": now_str
            })

    # 3. Add `role_id` to `company_users` and backfill
    cu_cols, _, _, _ = _get_existing_metadata(conn, 'company_users')
    if 'role_id' not in cu_cols:
        op.add_column('company_users', sa.Column('role_id', sa.Integer(), nullable=True))
    
    # Load roles map in Python to avoid cross-table collation mix errors
    roles_rows = conn.execute(sa.text("SELECT id, name FROM roles")).fetchall()
    roles_map = {r[1]: r[0] for r in roles_rows}
    roles_map['Owner'] = roles_map.get('Admin', 4)

    for rname, rid in roles_map.items():
        conn.execute(sa.text("UPDATE company_users SET role_id = :rid WHERE role = :rname AND role_id IS NULL"), {"rid": rid, "rname": rname})
    conn.execute(sa.text("UPDATE company_users SET role_id = 12 WHERE role_id IS NULL"))
    add_fk('fk_cu_role', 'company_users', 'roles', ['role_id'], ['id'], ondelete='RESTRICT')

    # 4. Add `role_id` to `role_permissions` and backfill
    rp_cols, _, _, _ = _get_existing_metadata(conn, 'role_permissions')
    if 'role_id' not in rp_cols:
        op.add_column('role_permissions', sa.Column('role_id', sa.Integer(), nullable=True))

    for rname, rid in roles_map.items():
        conn.execute(sa.text("UPDATE role_permissions SET role_id = :rid WHERE role_name = :rname AND role_id IS NULL"), {"rid": rid, "rname": rname})

    # Seed Admin, Manager, and Staff role permissions if not existing
    conn.execute(sa.text("""
        INSERT IGNORE INTO role_permissions (role_name, role_id, permission_id)
        SELECT 'Admin', 4, p.id FROM permissions p
        WHERE p.module NOT IN ('organisation', 'company')
        AND NOT EXISTS (
            SELECT 1 FROM role_permissions rp WHERE rp.role_id = 4 AND rp.permission_id = p.id
        )
    """))
    conn.execute(sa.text("""
        INSERT IGNORE INTO role_permissions (role_name, role_id, permission_id)
        SELECT 'Manager', 5, p.id FROM permissions p
        WHERE (
            (p.module = 'inventory' AND p.action IN ('create', 'read', 'update', 'export')) OR
            (p.module = 'assets' AND p.action IN ('create', 'read', 'update')) OR
            (p.module = 'hr' AND p.action IN ('create', 'read', 'update')) OR
            (p.module = 'sales' AND p.action = 'read') OR
            (p.module = 'purchases' AND p.action = 'read') OR
            (p.module = 'ledger' AND p.action = 'read')
        )
        AND NOT EXISTS (
            SELECT 1 FROM role_permissions rp WHERE rp.role_id = 5 AND rp.permission_id = p.id
        )
    """))
    conn.execute(sa.text("""
        INSERT IGNORE INTO role_permissions (role_name, role_id, permission_id)
        SELECT 'Staff', 10, p.id FROM permissions p
        WHERE p.action = 'read' AND p.module IN ('inventory', 'assets')
        AND NOT EXISTS (
            SELECT 1 FROM role_permissions rp WHERE rp.role_id = 10 AND rp.permission_id = p.id
        )
    """))

    add_fk('fk_rp_role', 'role_permissions', 'roles', ['role_id'], ['id'], ondelete='CASCADE')
    add_uq('uq_role_perm_role_permission', 'role_permissions', ['role_id', 'permission_id'])

    # 5. Add `role_id` to `organisation_users` and backfill
    ou_cols, _, _, _ = _get_existing_metadata(conn, 'organisation_users')
    if 'role_id' not in ou_cols:
        op.add_column('organisation_users', sa.Column('role_id', sa.Integer(), nullable=True))

    for rname, rid in roles_map.items():
        conn.execute(sa.text("UPDATE organisation_users SET role_id = :rid WHERE role = :rname AND role_id IS NULL"), {"rid": rid, "rname": rname})
    conn.execute(sa.text("UPDATE organisation_users SET role_id = 2 WHERE role_id IS NULL AND role = 'OrgAdmin'"))
    add_fk('fk_ou_role', 'organisation_users', 'roles', ['role_id'], ['id'], ondelete='RESTRICT')
    add_uq('uq_org_user', 'organisation_users', ['organisation_id', 'user_id'])

    # 6. Add Foreign Key companies(organisation_id) -> organisations(id)
    add_fk('fk_companies_organisation', 'companies', 'organisations', ['organisation_id'], ['id'], ondelete='RESTRICT')

    # 7. Add `scope` and `organisation_id` to `app_configurations`
    ac_cols, _, _, _ = _get_existing_metadata(conn, 'app_configurations')
    if 'scope' not in ac_cols:
        op.add_column('app_configurations', sa.Column('scope', sa.String(50), nullable=True, server_default='company'))
        conn.execute(sa.text("UPDATE app_configurations SET scope = 'company' WHERE scope IS NULL"))
    if 'organisation_id' not in ac_cols:
        op.add_column('app_configurations', sa.Column('organisation_id', sa.Integer(), nullable=True))
    add_fk('fk_app_cfg_org', 'app_configurations', 'organisations', ['organisation_id'], ['id'], ondelete='CASCADE')

    # 8. Add `status` to `users`
    u_cols, _, _, _ = _get_existing_metadata(conn, 'users')
    if 'status' not in u_cols:
        op.add_column('users', sa.Column('status', sa.String(50), nullable=True, server_default='Active'))
        conn.execute(sa.text("UPDATE users SET status = 'Active' WHERE status IS NULL"))

    # 9. Add indexes to `audit_logs`
    _, _, _, al_idxs = _get_existing_metadata(conn, 'audit_logs')
    if 'ix_audit_logs_company_id' not in al_idxs:
        op.create_index('ix_audit_logs_company_id', 'audit_logs', ['company_id'], unique=False)
    if 'ix_audit_logs_org_id' not in al_idxs:
        op.create_index('ix_audit_logs_org_id', 'audit_logs', ['organisation_id'], unique=False)
    if 'ix_audit_logs_user_id' not in al_idxs:
        op.create_index('ix_audit_logs_user_id', 'audit_logs', ['user_id'], unique=False)
    if 'ix_audit_logs_created_at' not in al_idxs:
        op.create_index('ix_audit_logs_created_at', 'audit_logs', ['created_at'], unique=False)


def downgrade():
    conn = op.get_bind()

    def drop_fk(name, table):
        _, fks, _, _ = _get_existing_metadata(conn, table)
        if name in fks:
            op.drop_constraint(name, table, type_='foreignkey')

    def drop_uq(name, table):
        _, _, uqs, _ = _get_existing_metadata(conn, table)
        if name in uqs:
            op.drop_constraint(name, table, type_='unique')

    # 1. Drop audit_logs indexes
    _, _, _, al_idxs = _get_existing_metadata(conn, 'audit_logs')
    if 'ix_audit_logs_created_at' in al_idxs:
        op.drop_index('ix_audit_logs_created_at', table_name='audit_logs')
    if 'ix_audit_logs_user_id' in al_idxs:
        op.drop_index('ix_audit_logs_user_id', table_name='audit_logs')
    if 'ix_audit_logs_org_id' in al_idxs:
        op.drop_index('ix_audit_logs_org_id', table_name='audit_logs')
    if 'ix_audit_logs_company_id' in al_idxs:
        op.drop_index('ix_audit_logs_company_id', table_name='audit_logs')

    # 2. Drop users.status
    u_cols, _, _, _ = _get_existing_metadata(conn, 'users')
    if 'status' in u_cols:
        op.drop_column('users', 'status')

    # 3. Drop app_configurations extensions
    drop_fk('fk_app_cfg_org', 'app_configurations')
    ac_cols, _, _, _ = _get_existing_metadata(conn, 'app_configurations')
    if 'organisation_id' in ac_cols:
        op.drop_column('app_configurations', 'organisation_id')
    if 'scope' in ac_cols:
        op.drop_column('app_configurations', 'scope')

    # 4. Drop companies FK
    drop_fk('fk_companies_organisation', 'companies')

    # 5. Drop organisation_users constraints & role_id
    drop_fk('fk_ou_role', 'organisation_users')
    drop_uq('uq_org_user', 'organisation_users')
    ou_cols, _, _, _ = _get_existing_metadata(conn, 'organisation_users')
    if 'role_id' in ou_cols:
        op.drop_column('organisation_users', 'role_id')

    # 6. Drop role_permissions constraints & role_id
    drop_fk('fk_rp_role', 'role_permissions')
    drop_uq('uq_role_perm_role_permission', 'role_permissions')
    rp_cols, _, _, _ = _get_existing_metadata(conn, 'role_permissions')
    if 'role_id' in rp_cols:
        op.drop_column('role_permissions', 'role_id')

    # 7. Drop company_users constraints & role_id
    drop_fk('fk_cu_role', 'company_users')
    cu_cols, _, _, _ = _get_existing_metadata(conn, 'company_users')
    if 'role_id' in cu_cols:
        op.drop_column('company_users', 'role_id')

    # 8. Drop roles table
    insp = sa.inspect(conn)
    if 'roles' in set(insp.get_table_names()):
        drop_fk('fk_roles_company', 'roles')
        drop_fk('fk_roles_organisation', 'roles')
        op.drop_table('roles')
