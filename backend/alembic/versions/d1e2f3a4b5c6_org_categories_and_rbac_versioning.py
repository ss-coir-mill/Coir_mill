"""org_categories_and_rbac_versioning

Revision ID: d1e2f3a4b5c6
Revises: c9d3e5f2a1b4
Create Date: 2026-11-02 14:15:00.000000

Adds tables and columns for:
- Category versioning (asset_type_versions)
- Category-level document requirements (asset_document_requirements)
- Document expiry notification tracking (asset_document_notifications)
- Layered company extensions (scope, company_id on asset_sections & asset_field_definitions)
- Asset category version binding (category_version_id on universal_assets)
- Document instance tracking (requirement_id, version_number, is_current_version, verification_status on universal_asset_documents)
"""
from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import mysql

# revision identifiers, used by Alembic.
revision = 'd1e2f3a4b5c6'
down_revision = 'c9d3e5f2a1b4'
branch_labels = None
depends_on = None


def upgrade():
    conn = op.get_bind()

    # 1. Update asset_types
    # Add current_version if not present
    op.add_column('asset_types', sa.Column('current_version', sa.Integer(), nullable=False, server_default='1'))

    # 2. Update asset_sections with scope and company_id for layered company extensions
    op.add_column('asset_sections', sa.Column('scope', sa.String(length=20), nullable=False, server_default='organization'))
    op.add_column('asset_sections', sa.Column('company_id', sa.Integer(), nullable=True))
    op.create_foreign_key('fk_asset_sections_company', 'asset_sections', 'companies', ['company_id'], ['id'], ondelete='CASCADE')
    op.create_index('ix_asset_sections_company_id', 'asset_sections', ['company_id'])

    # 3. Update asset_field_definitions with scope and company_id
    op.add_column('asset_field_definitions', sa.Column('scope', sa.String(length=20), nullable=False, server_default='organization'))
    op.add_column('asset_field_definitions', sa.Column('company_id', sa.Integer(), nullable=True))
    op.create_foreign_key('fk_asset_field_defs_company', 'asset_field_definitions', 'companies', ['company_id'], ['id'], ondelete='CASCADE')
    op.create_index('ix_asset_field_defs_company_id', 'asset_field_definitions', ['company_id'])

    # 4. Create asset_type_versions table
    op.create_table(
        'asset_type_versions',
        sa.Column('id', sa.Integer(), autoincrement=True, nullable=False),
        sa.Column('asset_type_id', sa.Integer(), nullable=False),
        sa.Column('version_number', sa.Integer(), nullable=False),
        sa.Column('schema_snapshot_json', mysql.LONGTEXT(), nullable=False),
        sa.Column('change_summary', sa.String(length=255), nullable=True),
        sa.Column('published_by_user_id', sa.Integer(), nullable=True),
        sa.Column('published_at', sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.PrimaryKeyConstraint('id'),
        sa.ForeignKeyConstraint(['asset_type_id'], ['asset_types.id'], name='fk_asset_version_type', ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['published_by_user_id'], ['users.id'], name='fk_asset_version_user', ondelete='SET NULL'),
        sa.UniqueConstraint('asset_type_id', 'version_number', name='uq_asset_type_version')
    )
    op.create_index('ix_asset_type_versions_lookup', 'asset_type_versions', ['asset_type_id', 'version_number'])

    # 5. Create asset_document_requirements table
    op.create_table(
        'asset_document_requirements',
        sa.Column('id', sa.Integer(), autoincrement=True, nullable=False),
        sa.Column('asset_type_id', sa.Integer(), nullable=False),
        sa.Column('document_name', sa.String(length=150), nullable=False),
        sa.Column('document_code', sa.String(length=50), nullable=False),
        sa.Column('description', sa.Text(), nullable=True),
        sa.Column('scope', sa.String(length=20), nullable=False, server_default='organization'),
        sa.Column('company_id', sa.Integer(), nullable=True),
        sa.Column('is_required', sa.Boolean(), nullable=False, server_default=sa.text('0')),
        sa.Column('allow_multiple', sa.Boolean(), nullable=False, server_default=sa.text('0')),
        sa.Column('track_expiry', sa.Boolean(), nullable=False, server_default=sa.text('1')),
        sa.Column('lead_days_critical', sa.Integer(), nullable=False, server_default='7'),
        sa.Column('lead_days_warning', sa.Integer(), nullable=False, server_default='30'),
        sa.Column('lead_days_upcoming', sa.Integer(), nullable=False, server_default='60'),
        sa.Column('sort_order', sa.Integer(), nullable=False, server_default='0'),
        sa.Column('is_active', sa.Boolean(), nullable=False, server_default=sa.text('1')),
        sa.Column('created_at', sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.Column('updated_at', sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.PrimaryKeyConstraint('id'),
        sa.ForeignKeyConstraint(['asset_type_id'], ['asset_types.id'], name='fk_doc_req_type', ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['company_id'], ['companies.id'], name='fk_doc_req_company', ondelete='CASCADE'),
        sa.UniqueConstraint('asset_type_id', 'scope', 'company_id', 'document_code', name='uq_doc_req_type_code')
    )
    op.create_index('ix_doc_req_asset_type', 'asset_document_requirements', ['asset_type_id', 'is_active'])

    # 6. Update universal_assets to bind to category_version_id
    op.add_column('universal_assets', sa.Column('category_version_id', sa.Integer(), nullable=True))
    op.create_foreign_key('fk_universal_asset_category_version', 'universal_assets', 'asset_type_versions', ['category_version_id'], ['id'], ondelete='RESTRICT')
    op.create_index('ix_universal_assets_cat_version', 'universal_assets', ['category_version_id'])

    # 7. Update universal_asset_documents for requirement mapping and versioning
    op.add_column('universal_asset_documents', sa.Column('requirement_id', sa.Integer(), nullable=True))
    op.add_column('universal_asset_documents', sa.Column('version_number', sa.Integer(), nullable=False, server_default='1'))
    op.add_column('universal_asset_documents', sa.Column('is_current_version', sa.Boolean(), nullable=False, server_default=sa.text('1')))
    op.add_column('universal_asset_documents', sa.Column('verification_status', sa.String(length=50), nullable=False, server_default='Pending'))
    op.create_foreign_key('fk_asset_doc_requirement', 'universal_asset_documents', 'asset_document_requirements', ['requirement_id'], ['id'], ondelete='SET NULL')
    op.create_index('ix_asset_doc_current_expiry', 'universal_asset_documents', ['asset_id', 'is_current_version', 'expiry_date'])

    # 8. Create asset_document_notifications table (deduplication)
    op.create_table(
        'asset_document_notifications',
        sa.Column('id', sa.Integer(), autoincrement=True, nullable=False),
        sa.Column('document_id', sa.Integer(), nullable=False),
        sa.Column('asset_id', sa.Integer(), nullable=False),
        sa.Column('company_id', sa.Integer(), nullable=False),
        sa.Column('notification_stage', sa.String(length=30), nullable=False),
        sa.Column('days_remaining', sa.Integer(), nullable=False),
        sa.Column('notified_at', sa.DateTime(), nullable=False, server_default=sa.func.now()),
        sa.PrimaryKeyConstraint('id'),
        sa.ForeignKeyConstraint(['document_id'], ['universal_asset_documents.id'], name='fk_doc_notif_doc', ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['asset_id'], ['universal_assets.id'], name='fk_doc_notif_asset', ondelete='CASCADE'),
        sa.ForeignKeyConstraint(['company_id'], ['companies.id'], name='fk_doc_notif_company', ondelete='CASCADE'),
        sa.UniqueConstraint('document_id', 'notification_stage', name='uq_doc_notif_stage')
    )
    op.create_index('ix_doc_notif_lookup', 'asset_document_notifications', ['document_id', 'notification_stage'])


def downgrade():
    op.drop_table('asset_document_notifications')
    op.drop_constraint('fk_asset_doc_requirement', 'universal_asset_documents', type_='foreignkey')
    op.drop_index('ix_asset_doc_current_expiry', 'universal_asset_documents')
    op.drop_column('universal_asset_documents', 'verification_status')
    op.drop_column('universal_asset_documents', 'is_current_version')
    op.drop_column('universal_asset_documents', 'version_number')
    op.drop_column('universal_asset_documents', 'requirement_id')

    op.drop_constraint('fk_universal_asset_category_version', 'universal_assets', type_='foreignkey')
    op.drop_index('ix_universal_assets_cat_version', 'universal_assets')
    op.drop_column('universal_assets', 'category_version_id')

    op.drop_table('asset_document_requirements')
    op.drop_table('asset_type_versions')

    op.drop_constraint('fk_asset_field_defs_company', 'asset_field_definitions', type_='foreignkey')
    op.drop_index('ix_asset_field_defs_company_id', 'asset_field_definitions')
    op.drop_column('asset_field_definitions', 'company_id')
    op.drop_column('asset_field_definitions', 'scope')

    op.drop_constraint('fk_asset_sections_company', 'asset_sections', type_='foreignkey')
    op.drop_index('ix_asset_sections_company_id', 'asset_sections')
    op.drop_column('asset_sections', 'company_id')
    op.drop_column('asset_sections', 'scope')

    op.drop_column('asset_types', 'current_version')

