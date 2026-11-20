# Database Migration & Reconciliation

## Migration History
- The local MySQL database was fully migrated to support the multi-tenant architecture using Alembic.
- **Critical Safety Step:** `seed_legacy.py` successfully mapped all existing data in `ssms_db` to `Company 1` without data loss or corruption.
- An `offline_id` idempotency key was added to 14 tables via Alembic revision `1685a197e064` to prevent duplicate transaction entries.

## Reconciliation Status
- Local SQLite records are mapped reliably via `mob_txn_{id}` keys to prevent overlapping insertion.
- Record ownership is structurally proven by our pytest suite (Cross-tenant reads return `403 Forbidden`).

## Production Deployment Execution
1. Before running Alembic on Hostinger, execute a `mysqldump` of the production server if a prior database exists.
2. The initial deployment of the multi-tenant database MUST run `seed_legacy.py` to securely assign any old single-tenant records to a single legacy entity.
