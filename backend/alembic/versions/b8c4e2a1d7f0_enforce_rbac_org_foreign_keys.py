"""enforce_rbac_org_foreign_keys

Revision ID: b8c4e2a1d7f0
Revises: f5a1d7b8e9c2
Create Date: 2026-11-02 00:50:00.000000

"""
from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision = 'b8c4e2a1d7f0'
down_revision = 'f5a1d7b8e9c2'
branch_labels = None
depends_on = None


def upgrade():
    # 1. Clean up any invalid organization_id references in users and user_roles before applying FK
    op.execute(
        "UPDATE users SET organization_id = NULL "
        "WHERE organization_id IS NOT NULL "
        "AND organization_id NOT IN (SELECT organization_id FROM organizations)"
    )
    op.execute(
        "UPDATE user_roles SET organization_id = NULL "
        "WHERE organization_id IS NOT NULL "
        "AND organization_id NOT IN (SELECT organization_id FROM organizations)"
    )

    # 2. Add foreign key on users.organization_id -> organizations.organization_id (ON DELETE SET NULL)
    op.create_foreign_key(
        constraint_name="fk_users_organization",
        source_table="users",
        referent_table="organizations",
        local_cols=["organization_id"],
        remote_cols=["organization_id"],
        ondelete="SET NULL"
    )

    # 3. Add foreign key on user_roles.organization_id -> organizations.organization_id (ON DELETE CASCADE)
    op.create_foreign_key(
        constraint_name="fk_ur_organization",
        source_table="user_roles",
        referent_table="organizations",
        local_cols=["organization_id"],
        remote_cols=["organization_id"],
        ondelete="CASCADE"
    )


def downgrade():
    op.drop_constraint("fk_ur_organization", "user_roles", type_="foreignkey")
    op.drop_constraint("fk_users_organization", "users", type_="foreignkey")

