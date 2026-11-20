# Rollback and Restore Guide

## Backup Policy
Always execute a backup before running migrations on the Hostinger VPS.

### How to backup:
```bash
docker exec ssms_prod_mysql mysqldump -uroot -p${DB_PASSWORD} ssms_db > /root/ssms_db_backup_date.sql
```

## Rollback Policy
If a migration fails or corrupts data, **DO NOT run `alembic downgrade`**.

### Safe Restore Procedure:
1. Stop the application container to prevent further writes:
   ```bash
   docker stop ssms_prod_fastapi
   ```
2. Drop and recreate the database:
   ```bash
   docker exec -it ssms_prod_mysql mysql -uroot -p${DB_PASSWORD} -e "DROP DATABASE ssms_db; CREATE DATABASE ssms_db;"
   ```
3. Restore the SQL backup:
   ```bash
   cat /root/ssms_db_backup_date.sql | docker exec -i ssms_prod_mysql mysql -uroot -p${DB_PASSWORD} ssms_db
   ```
4. Restart the API:
   ```bash
   docker start ssms_prod_fastapi
   ```
