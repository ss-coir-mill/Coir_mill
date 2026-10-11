"""add permission rate

Revision ID: d3b19b35e35f
Revises: 1685a197e064
Create Date: 2026-10-09 16:30:00.000000

"""
from alembic import op
import sqlalchemy as sa

# revision identifiers, used by Alembic.
revision = 'd3b19b35e35f'
down_revision = '1685a197e064'
branch_labels = None
depends_on = None

def upgrade():
    op.add_column('employees', sa.Column('permission_rate', sa.Float(), nullable=True))

def downgrade():
    op.drop_column('employees', 'permission_rate')
