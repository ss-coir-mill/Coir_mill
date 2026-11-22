"""phase2_governance_tables

Revision ID: e2f3a4b5c6d7
Revises: d1e2f3a4b5c6
Create Date: 2026-11-22 22:15:00.000000

Adds tables and columns for Phase 2 Centralized Governance:
- Additive cryptographic chaining & context columns on audit_logs
- audit_chain_heads: per-company cryptographic SHA-256 chain anchors
- idempotency_keys: two-phase mutation reservation and replay suppression
- record_verifications: Level 3 record verification and seal headers
- record_unlock_grants: bounded temporary unlock authorizations
- financial_amendments: immutable historical restatement and correction ledger
- daily_ledger_balances: Level 5 lock anchor and derived daily reconciliation checkpoint
- user_mfa_credentials: user RFC 6238 TOTP credential storage
"""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.engine.reflection import Inspector


# revision identifiers, used by Alembic.
revision = 'e2f3a4b5c6d7'
down_revision = 'd1e2f3a4b5c6'
branch_labels = None
depends_on = None


def upgrade():
    conn = op.get_bind()
    inspector = Inspector.from_engine(conn)
    existing_tables = inspector.get_table_names()

    # 1. Additive columns on audit_logs
    if 'audit_logs' in existing_tables:
        existing_cols = [c['name'] for c in inspector.get_columns('audit_logs')]
        
        if 'entry_hash' not in existing_cols:
            op.add_column('audit_logs', sa.Column('entry_hash', sa.String(64), nullable=True))
            op.create_index('idx_audit_entry_hash', 'audit_logs', ['entry_hash'])
            
        if 'previous_hash' not in existing_cols:
            op.add_column('audit_logs', sa.Column('previous_hash', sa.String(64), nullable=True))
            
        if 'chain_index' not in existing_cols:
            op.add_column('audit_logs', sa.Column('chain_index', sa.BigInteger(), nullable=True))
            op.create_index('idx_audit_company_chain', 'audit_logs', ['company_id', 'chain_index'])
            
        if 'is_tombstone' not in existing_cols:
            op.add_column('audit_logs', sa.Column('is_tombstone', sa.SmallInteger(), server_default='0', nullable=False))
            
        if 'correlation_id' not in existing_cols:
            op.add_column('audit_logs', sa.Column('correlation_id', sa.String(64), nullable=True))
            op.create_index('idx_audit_correlation_id', 'audit_logs', ['correlation_id'])
            
        if 'diff_hash' not in existing_cols:
            op.add_column('audit_logs', sa.Column('diff_hash', sa.String(64), nullable=True))
            
        if 'payload_hash' not in existing_cols:
            op.add_column('audit_logs', sa.Column('payload_hash', sa.String(64), nullable=True))

    # 2. Table: audit_chain_heads
    if 'audit_chain_heads' not in existing_tables:
        op.create_table(
            'audit_chain_heads',
            sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
            sa.Column('organisation_id', sa.Integer(), nullable=False, index=True),
            sa.Column('company_id', sa.Integer(), sa.ForeignKey('companies.id', ondelete='RESTRICT'), nullable=False, unique=True),
            sa.Column('head_index', sa.BigInteger(), server_default='0', nullable=False),
            sa.Column('last_log_hash', sa.String(64), nullable=False),
            sa.Column('last_log_id', sa.BigInteger(), nullable=False),
            sa.Column('algorithm', sa.String(32), server_default='SHA-256', nullable=False),
            sa.Column('updated_at', sa.DateTime(), server_default=sa.func.now(), nullable=False)
        )

    # 3. Table: idempotency_keys
    if 'idempotency_keys' not in existing_tables:
        op.create_table(
            'idempotency_keys',
            sa.Column('id', sa.BigInteger(), primary_key=True, autoincrement=True),
            sa.Column('organisation_id', sa.Integer(), nullable=False, index=True),
            sa.Column('company_id', sa.Integer(), sa.ForeignKey('companies.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('idempotency_key', sa.String(64), nullable=False),
            sa.Column('user_id', sa.Integer(), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=False),
            sa.Column('request_hash', sa.String(64), nullable=False),
            sa.Column('status', sa.String(20), server_default='IN_PROGRESS', nullable=False),
            sa.Column('response_code', sa.Integer(), nullable=True),
            sa.Column('response_body', sa.Text(), nullable=True),
            sa.Column('expires_at', sa.DateTime(), nullable=False, index=True),
            sa.Column('created_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.UniqueConstraint('company_id', 'idempotency_key', name='uq_idempotency_key')
        )

    # 4. Table: record_verifications
    if 'record_verifications' not in existing_tables:
        op.create_table(
            'record_verifications',
            sa.Column('id', sa.BigInteger(), primary_key=True, autoincrement=True),
            sa.Column('organisation_id', sa.Integer(), nullable=False, index=True),
            sa.Column('company_id', sa.Integer(), sa.ForeignKey('companies.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('target_table', sa.String(64), nullable=False),
            sa.Column('target_record_id', sa.BigInteger(), nullable=False),
            sa.Column('risk_tier', sa.String(20), server_default='TIER_1', nullable=False),
            sa.Column('verified_by', sa.Integer(), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('verifier_role', sa.String(64), nullable=False),
            sa.Column('verification_notes', sa.Text(), nullable=True),
            sa.Column('verification_metadata', sa.JSON(), nullable=True),
            sa.Column('is_active', sa.SmallInteger(), server_default='1', nullable=False),
            sa.Column('verified_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.Column('created_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.UniqueConstraint('target_table', 'target_record_id', 'is_active', name='uq_target_active_verification')
        )
        op.create_index('idx_verif_target', 'record_verifications', ['target_table', 'target_record_id'])

    # 5. Table: record_unlock_grants
    if 'record_unlock_grants' not in existing_tables:
        op.create_table(
            'record_unlock_grants',
            sa.Column('id', sa.BigInteger(), primary_key=True, autoincrement=True),
            sa.Column('organisation_id', sa.Integer(), nullable=False, index=True),
            sa.Column('company_id', sa.Integer(), sa.ForeignKey('companies.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('target_table', sa.String(64), nullable=False),
            sa.Column('target_record_id', sa.BigInteger(), nullable=False),
            sa.Column('unlocked_by', sa.Integer(), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('reason', sa.Text(), nullable=False),
            sa.Column('duration_hours', sa.Integer(), server_default='12', nullable=False),
            sa.Column('granted_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.Column('expires_at', sa.DateTime(), nullable=False, index=True),
            sa.Column('revoked_at', sa.DateTime(), nullable=True),
            sa.Column('revoked_by', sa.Integer(), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=True),
            sa.Column('status', sa.String(20), server_default='ACTIVE', nullable=False),
            sa.Column('created_at', sa.DateTime(), server_default=sa.func.now(), nullable=False)
        )
        op.create_index('idx_unlock_target', 'record_unlock_grants', ['target_table', 'target_record_id'])
        op.create_index('idx_unlock_status_expires', 'record_unlock_grants', ['status', 'expires_at'])

    # 6. Table: financial_amendments
    if 'financial_amendments' not in existing_tables:
        op.create_table(
            'financial_amendments',
            sa.Column('id', sa.BigInteger(), primary_key=True, autoincrement=True),
            sa.Column('organisation_id', sa.Integer(), nullable=False, index=True),
            sa.Column('company_id', sa.Integer(), sa.ForeignKey('companies.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('target_table', sa.String(64), nullable=False),
            sa.Column('target_record_id', sa.BigInteger(), nullable=False),
            sa.Column('amendment_type', sa.String(32), nullable=False),
            sa.Column('old_state', sa.JSON(), nullable=False),
            sa.Column('new_state', sa.JSON(), nullable=False),
            sa.Column('delta_amount', sa.Numeric(15, 2), nullable=True),
            sa.Column('reason', sa.Text(), nullable=False),
            sa.Column('policy_version', sa.String(32), server_default='2026.11-v1.1', nullable=False, index=True),
            sa.Column('unlock_grant_id', sa.BigInteger(), sa.ForeignKey('record_unlock_grants.id', ondelete='RESTRICT'), nullable=True),
            sa.Column('created_by', sa.Integer(), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=False),
            sa.Column('approved_by', sa.Integer(), sa.ForeignKey('users.id', ondelete='RESTRICT'), nullable=True),
            sa.Column('created_at', sa.DateTime(), server_default=sa.func.now(), nullable=False)
        )
        op.create_index('idx_amend_target', 'financial_amendments', ['target_table', 'target_record_id'])

    # 7. Table: daily_ledger_balances
    if 'daily_ledger_balances' not in existing_tables:
        op.create_table(
            'daily_ledger_balances',
            sa.Column('id', sa.BigInteger(), primary_key=True, autoincrement=True),
            sa.Column('organisation_id', sa.Integer(), nullable=False, index=True),
            sa.Column('company_id', sa.Integer(), sa.ForeignKey('companies.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('account_id', sa.Integer(), sa.ForeignKey('accounts.id', ondelete='RESTRICT'), nullable=False, index=True),
            sa.Column('ledger_date', sa.Date(), nullable=False, index=True),
            sa.Column('opening_balance', sa.Numeric(15, 2), server_default='0.00', nullable=False),
            sa.Column('total_credit', sa.Numeric(15, 2), server_default='0.00', nullable=False),
            sa.Column('total_debit', sa.Numeric(15, 2), server_default='0.00', nullable=False),
            sa.Column('closing_balance', sa.Numeric(15, 2), server_default='0.00', nullable=False),
            sa.Column('reconciled_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.Column('reconciliation_hash', sa.String(64), nullable=True),
            sa.Column('is_closed', sa.SmallInteger(), server_default='0', nullable=False),
            sa.Column('created_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.Column('updated_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.UniqueConstraint('company_id', 'account_id', 'ledger_date', name='uq_ledger_account_date')
        )

    # 8. Table: user_mfa_credentials
    if 'user_mfa_credentials' not in existing_tables:
        op.create_table(
            'user_mfa_credentials',
            sa.Column('id', sa.Integer(), primary_key=True, autoincrement=True),
            sa.Column('user_id', sa.Integer(), sa.ForeignKey('users.id', ondelete='CASCADE'), nullable=False, unique=True),
            sa.Column('secret_seed', sa.String(255), nullable=False),
            sa.Column('is_enabled', sa.Boolean(), server_default=sa.false(), nullable=False),
            sa.Column('recovery_codes', sa.Text(), nullable=True),
            sa.Column('last_verified_at', sa.DateTime(), nullable=True),
            sa.Column('created_at', sa.DateTime(), server_default=sa.func.now(), nullable=False),
            sa.Column('updated_at', sa.DateTime(), server_default=sa.func.now(), nullable=False)
        )


def downgrade():
    op.drop_table('user_mfa_credentials')
    op.drop_table('daily_ledger_balances')
    op.drop_table('financial_amendments')
    op.drop_table('record_unlock_grants')
    op.drop_table('record_verifications')
    op.drop_table('idempotency_keys')
    op.drop_table('audit_chain_heads')
    
    # Drop additive columns on audit_logs
    op.drop_index('idx_audit_correlation_id', table_name='audit_logs')
    op.drop_index('idx_audit_company_chain', table_name='audit_logs')
    op.drop_index('idx_audit_entry_hash', table_name='audit_logs')
    op.drop_column('audit_logs', 'payload_hash')
    op.drop_column('audit_logs', 'diff_hash')
    op.drop_column('audit_logs', 'correlation_id')
    op.drop_column('audit_logs', 'is_tombstone')
    op.drop_column('audit_logs', 'chain_index')
    op.drop_column('audit_logs', 'previous_hash')
    op.drop_column('audit_logs', 'entry_hash')
