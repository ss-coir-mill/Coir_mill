# Trakly Database Backup Report

**Audit & Backup Timestamp (UTC):** `2026-12-30T07:19:22Z` (`full_audit_backup_20261230_071922`)  
**Target Database:** `u528000132_ssms_db` (Hostinger MariaDB, accessed via VPS `/etc/ssms/ssms.env`; **zero secrets printed or committed**)  
**Status:** **VERIFIED & IMMUTABLE** (Zero production writes or DDL executed)

---

## 1. Existing Backup Configuration Review

- **Existing Codebase Script (`backend/backup_database.py`):** Generates application-level `INSERT` statements via SQLAlchemy `inspect(engine)` only — it **omits `CREATE TABLE` DDL, indexes, foreign keys, `organisations` view DDL, routines, triggers, and events**. Should not be used as the sole disaster-recovery mechanism.
- **VPS Pre-Deployment Backups (`/opt/ssms/backups/db/`):** Contains timestamped gzipped `mysqldump` archives (most recent prior dump: `ssms_pre_v1_0_27_20261230_062810.sql.gz`, `3,116,119` bytes), plus `/opt/ssms/backups/` historical dumps (`pre_trakly_*`, `mariadb_pre_*`).
- **Offline Audit Snapshot (`c:\ssms\database_audit_20261230\`):** Read-only CSV/markdown schema and row export taken at `2026-12-30T05:29:29Z` (`5,602` base-table rows across `96` base tables + `1` view `organisations`).

---

## 2. Full Immutable Backup + Separate Working Copy Created

A complete point-in-time backup was captured using a single consistent `--single-transaction` `mysqldump` snapshot plus single-connection read-only `information_schema` & BLOB verification, stored in **two separated copies**:

| Copy Role | VPS Path (`/opt/ssms/backups/full_audit_backup_20261230_071922/`) | Local Workstation Mirror (`c:\ssms\db_full_backup_20261230\`) | Protection |
|---|---|---|---|
| **Immutable Original** | `immutable_original/` | `immutable_original/` | Read-only (`0444` files / `0555` dirs on VPS; `+R` on Windows) |
| **Separate Working Copy** | `working_copy/` | `working_copy/` | Writable copy for offline SQL parse / test-restore dry runs |

### Inventory & Exact Cryptographic Checksums (`immutable_original/`)

| File | Exact Size (Bytes) | SHA-256 | Contents |
|---|---:|---|---|
| `u528000132_ssms_db_full.sql` | `7,806,530` | `32e37afe44394cf7072997eb47a55e5f988d235e1a742a579b0ea3f241f021fa` | Full DDL + data (`--single-transaction --routines --triggers --events --hex-blob --create-options --add-drop-table --complete-insert`) for all 96 base tables + `organisations` view |
| `u528000132_ssms_db_full.sql.gz` | `3,386,367` | `25473477924a8d9a074e744be22e949915a0c4d086876152d8f88e529c48b362` | Gzip level-9 compressed full backup |
| `u528000132_ssms_db_schema.sql` | `137,809` | `eeab3e882a9912cf9292ffffa0c48294e368b54b529542f43557826a456e4cba` | Schema-only DDL (tables, indexes, unique keys, 149 foreign keys, `organisations` view, routines/triggers/events) |
| `u528000132_ssms_db_data.sql` | `7,669,961` | `f08e159ed86429780f187645a9c47fd64227e08c09e5a9d07cef608c280f580e` | Data-only `--hex-blob --complete-insert` dump |
| `uploads_backup.tar.gz` | `3,227,283` | `c81fcb3a17400a8f796afe419158556939e9d2b78fc2ad945aee0291e5e608d6` | Full archive of `/opt/ssms/Coir_mill/backend/uploads/` (`4` root files + `8` files under `employee_avatars/`) |
| `alembic_and_migrations.tar.gz` | `15,183` | `6c80daf61f93c5719ca7a4606e90a1a9be523a054902091079dbd27a15b13794` | `backend/alembic/`, `backend/migrations/`, `backend/alembic.ini` |
| `backup_manifest.json` | `25,468` | `4dbbe1f23059420e40e5cc539803e96c4a3644ff951a629b6f4645c4cc504c0a` | Live object/row counts, sizes, `alembic_version`, blob verification |
| `backup_verification.json` | `1,652` | `5330c5280d0e1deba3555e741ca160d4255797d9f1d89190d1c67768291d689d` | Cross-verification of SQL parse vs live counts |
| `SHA256SUMS.txt` | `2,762` | — | Combined SHA-256 manifest (23 artifacts verified) |

### Binary Blob Verification (`binary_blobs_export/`, 15 rows total)

1. **`asset_document_blobs` (4 rows):**
   - `17_23_doc_23.bin` (`65,535` bytes), `19_25_doc_25.bin` (`65,535` bytes), `20_26_doc_26.bin` (`65,535` bytes), `21_27_doc_27.bin` (`441,837` bytes).
   - *Technical observation:* Rows `17, 19, 20` are exact `65,535`-byte values (`BLOB` 64 KiB boundary from earlier upload storage before upgrading to `LONGBLOB`); row `21` (`441,837` bytes) confirms `LONGBLOB` is active in live MariaDB (`database_schema.csv` confirms `longblob` on `asset_document_blobs.blob_data`).
2. **`stored_media_blobs` (11 rows at `07:19:22Z`):**
   - `1_org_1797395870_125ddca3.jpg` (`19,326` bytes — `SS Group` org logo)
   - `2_avatar_1000013_1797396467.jpg` (`91,995` bytes — `saravanan` avatar)
   - `3_avatar_1000016_1797658087.png` (`309,910` bytes — `kuppusamy` avatar)
   - `4..11` (`8` employee avatars for `emp_100008_88938`, `88953..88957`, `88962`, `88963`, sizes `157,189` to `353,295` bytes).
   - Every blob's extracted byte size matched the live DB `file_size`/length (`all_blobs_sha_or_size_ok: true`).

---

## 3. Integrity Verification Summary

| Check | Result |
|---|---|
| `CREATE TABLE` count in `u528000132_ssms_db_full.sql` | `96` (matches live `information_schema` `96` base tables) |
| `VIEW` DDL preserved (`organisations`) | Verified lines 3220–3230 in `u528000132_ssms_db_full.sql` & `_schema.sql` |
| Foreign Keys / Indexes / Triggers / Routines | `149` FKs, `619` index-column entries, `0` triggers, `0` routines, `0` events |
| Live total base-table rows at dump time (`07:19:22Z`) | `5,609` rows (`+7` rows vs `05:29:29Z` CSV audit from recent Dec 30 employee avatar uploads) |
| Populated tables with `INSERT` statements in SQL dump | `55` populated tables (`60` `INSERT` statements total) |
| `alembic_version` recorded in DB | `d1e2f3a4b5c6` |
| `sha256sum -c SHA256SUMS.txt` on VPS | `23 / 23 OK` |
| Local SHA-256 verification after `scp` | `23` files verified, `0` mismatches |
| Hostinger MariaDB writes during backup | `0` (strictly read-only `mysqldump` + `SELECT`) |
