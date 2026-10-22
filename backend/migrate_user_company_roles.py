import sys
import logging
from sqlalchemy import text, inspect
import database

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("migration")

def run_migration():
    engine = database.engine
    logger.info("Connecting to database: %s", engine.url)
    insp = inspect(engine)

    with engine.begin() as conn:
        # 1. Create role_companies table if not exists
        if "role_companies" not in insp.get_table_names():
            logger.info("Creating table `role_companies`...")
            conn.execute(text("""
                CREATE TABLE IF NOT EXISTS `role_companies` (
                  `id` INT AUTO_INCREMENT PRIMARY KEY,
                  `role_id` INT NOT NULL,
                  `company_id` INT NOT NULL,
                  CONSTRAINT `fk_rc_role` FOREIGN KEY (`role_id`) REFERENCES `roles`(`id`) ON DELETE CASCADE,
                  CONSTRAINT `fk_rc_company` FOREIGN KEY (`company_id`) REFERENCES `companies`(`id`) ON DELETE CASCADE,
                  UNIQUE KEY `uq_role_company` (`role_id`, `company_id`)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
            """))
            logger.info("Created table `role_companies`.")
        else:
            logger.info("Table `role_companies` already exists.")

        # 2. Inspect user_company_permissions columns
        ucp_cols = [c["name"] for c in insp.get_columns("user_company_permissions")]
        logger.info("Current user_company_permissions columns: %s", ucp_cols)

        if "role_id" not in ucp_cols:
            logger.info("Adding column `role_id` to `user_company_permissions`...")
            conn.execute(text("ALTER TABLE user_company_permissions ADD COLUMN role_id INT NULL;"))
            logger.info("Added `role_id` column.")

        # 3. Map existing assignments
        # Fetch all roles to map role_name -> role_id
        roles_rows = conn.execute(text("SELECT id, name FROM roles")).mappings().all()
        role_map = {r["name"].lower(): r["id"] for r in roles_rows}
        logger.info("Role mappings: %s", role_map)

        # Fetch users
        users_rows = conn.execute(text("SELECT id, username, role, company_id FROM users")).mappings().all()
        user_role_map = {u["id"]: role_map.get((u["role"] or "").lower(), 12) for u in users_rows}
        logger.info("User role IDs: %s", user_role_map)

        # Inspect distinct (user_id, company_id) in user_company_permissions
        ucp_pairs = conn.execute(text("""
            SELECT user_id, company_id, MIN(id) as keep_id, COUNT(*) as cnt
            FROM user_company_permissions
            GROUP BY user_id, company_id
        """)).mappings().all()

        for p in ucp_pairs:
            uid = p["user_id"]
            cid = p["company_id"]
            keep_id = p["keep_id"]
            assigned_role_id = user_role_map.get(uid, 12)

            logger.info("Migrating user %s in company %s: setting role_id=%s on record id=%s", uid, cid, assigned_role_id, keep_id)
            conn.execute(text("""
                UPDATE user_company_permissions
                SET role_id = :role_id
                WHERE id = :keep_id
            """), {"role_id": assigned_role_id, "keep_id": keep_id})

            # Delete the extra redundant rows for this (user_id, company_id)
            conn.execute(text("""
                DELETE FROM user_company_permissions
                WHERE user_id = :uid AND company_id = :cid AND id != :keep_id
            """), {"uid": uid, "cid": cid, "keep_id": keep_id})

        # Also ensure all active users have an entry in user_company_permissions
        for u in users_rows:
            uid = u["id"]
            cid = u["company_id"] or 1
            assigned_role_id = role_map.get((u["role"] or "").lower(), 12)
            exist = conn.execute(text("""
                SELECT id FROM user_company_permissions
                WHERE user_id = :uid AND company_id = :cid
            """), {"uid": uid, "cid": cid}).first()
            if not exist:
                logger.info("Inserting missing user_company_permissions for user %s (%s) in company %s with role_id=%s", uid, u["username"], cid, assigned_role_id)
                conn.execute(text("""
                    INSERT INTO user_company_permissions (company_id, user_id, role_id, is_granted)
                    VALUES (:cid, :uid, :role_id, 1)
                """), {"cid": cid, "uid": uid, "role_id": assigned_role_id})

        # 4. Update constraints
        existing_fks = [fk["name"] for fk in insp.get_foreign_keys("user_company_permissions")]
        logger.info("Existing FKs on user_company_permissions: %s", existing_fks)

        if "user_company_permissions_ibfk_3" in existing_fks:
            logger.info("Dropping FK `user_company_permissions_ibfk_3` (permission_id)...")
            try:
                conn.execute(text("ALTER TABLE user_company_permissions DROP FOREIGN KEY user_company_permissions_ibfk_3;"))
            except Exception as e:
                logger.warning("Could not drop FK user_company_permissions_ibfk_3: %s", e)

        existing_indexes = [idx["name"] for idx in insp.get_indexes("user_company_permissions")]
        logger.info("Existing indexes: %s", existing_indexes)

        # First add dedicated index on company_id so FK company_id is satisfied
        if "ix_ucp_company_id" not in existing_indexes:
            logger.info("Adding index `ix_ucp_company_id` on company_id...")
            conn.execute(text("ALTER TABLE user_company_permissions ADD INDEX ix_ucp_company_id (company_id);"))

        # Re-fetch indexes
        if "uq_ucp_comp_user_perm" in existing_indexes:
            logger.info("Dropping unique index `uq_ucp_comp_user_perm`...")
            try:
                conn.execute(text("ALTER TABLE user_company_permissions DROP INDEX uq_ucp_comp_user_perm;"))
            except Exception as e:
                logger.warning("Could not drop index uq_ucp_comp_user_perm: %s", e)

        if "permission_id" in existing_indexes:
            logger.info("Dropping index `permission_id`...")
            try:
                conn.execute(text("ALTER TABLE user_company_permissions DROP INDEX permission_id;"))
            except Exception as e:
                logger.warning("Could not drop index permission_id: %s", e)

        # Make permission_id nullable if present
        if "permission_id" in ucp_cols:
            try:
                conn.execute(text("ALTER TABLE user_company_permissions MODIFY COLUMN permission_id INT NULL;"))
            except Exception as e:
                logger.warning("Could not modify permission_id column: %s", e)

        # Add fk_ucp_role if not present
        if "fk_ucp_role" not in existing_fks:
            logger.info("Adding FK `fk_ucp_role` referencing roles(id)...")
            try:
                conn.execute(text("""
                    ALTER TABLE user_company_permissions
                    ADD CONSTRAINT `fk_ucp_role` FOREIGN KEY (`role_id`) REFERENCES `roles`(`id`) ON DELETE CASCADE;
                """))
            except Exception as e:
                logger.warning("Could not add fk_ucp_role: %s", e)

        # Add uq_ucp_comp_user_role if not present
        if "uq_ucp_comp_user_role" not in existing_indexes:
            logger.info("Adding unique constraint `uq_ucp_comp_user_role`...")
            try:
                conn.execute(text("""
                    ALTER TABLE user_company_permissions
                    ADD UNIQUE KEY `uq_ucp_comp_user_role` (`company_id`, `user_id`, `role_id`);
                """))
            except Exception as e:
                logger.warning("Could not add uq_ucp_comp_user_role: %s", e)

    logger.info("Migration completed successfully!")

if __name__ == "__main__":
    run_migration()
