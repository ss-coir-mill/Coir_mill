# SS Coir / SSMS Account Manager — Complete Technical Architecture Audit
## 11. Offline Sync & Conflict Handling

---

### 1. Synchronization Architecture

The synchronization subsystem connects the client-side SQLite database ([`DatabaseHelper`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/database_helper.dart)) and the cloud MySQL database ([`models.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/models.py)). It is implemented across two mirrored components:
* **Client Synchronization Engine:** [`frontend/lib/services/sync_service.dart`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart) (817 lines).
* **Backend Universal Sync Router:** [`backend/routers/sync_router.py`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py) (410 lines).

---

### 2. The 45 Synchronized Tables & Ordering Topology

Foreign key integrity during batch ingestion requires strict topological ordering. [`SyncService.syncTables`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L175) and [`backend/routers/sync_router.py:SYNC_TABLES`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L9) process tables in the exact order below:

```text
Dependency Order (Parents First, Children Second):
 1. company_profile                 24. gst_invoice_items
 2. app_configurations              25. attendances
 3. product_types                   26. wage_records
 4. unit_configs                    27. payrolls
 5. clients                         28. job_work_entries
 6. vendors                         29. transactions
 7. products                        30. inventory_ledger
 8. ratio_configs                   31. expenses
 9. employees                       32. expense_cost_items
10. job_types                       33. expense_attachments
11. accounts                        34. vehicle_documents
12. assets                          35. vehicle_maintenance_records
13. vehicles                        36. vehicle_maintenance_particulars
14. spare_part_categories           37. vehicle_maintenance_documents
15. spare_parts                     38. factory_assets
16. expense_types                   39. factory_maintenance_records
17. expense_cost_fields             40. factory_maintenance_particulars
18. product_entries                 41. asset_expenses
19. raw_material_purchases          42. asset_expense_parts
20. invoices                        43. asset_maintenance
21. invoice_items                   44. asset_maintenance_parts
22. gst_customers                   45. asset_documents
23. gst_invoices
```

---

### 3. Record Identity & Deterministic UUIDs

To prevent primary key ID collision across multiple independent client devices:
1. **Device Fingerprint:** Each device generates and stores a persistent device identifier in `SharedPreferences` (e.g. `mob_74821`).
2. **`offline_id` Assembly:** Before pushing a new SQLite row, [`SyncService`](file:///c:/work/SampleApps/ssms_account_manager/frontend/lib/services/sync_service.dart#L331) assigns:
   $$\text{offline\_id} = \text{deviceId} + \text{"\_"} + \text{tableName} + \text{"\_"} + \text{localId}$$
   *Example:* `mob_74821_gst_invoices_14`.
3. **Database Column:** The `offline_id` column is indexed in both SQLite and MySQL (`VARCHAR(255) INDEX`), establishing a universal cross-system identifier.

---

### 4. Dirty Tracking & Tombstone Deletion Protocol

#### Dirty Flag Life Cycle (`is_dirty`)
* **Mutation:** When any screen or service creates or modifies a SQLite row, it explicitly sets `'is_dirty': 1`.
* **Push Filtering:** The sync query selects only pending mutations:
  ```sql
  SELECT * FROM {tableName} WHERE is_dirty = 1 OR offline_id IS NULL OR offline_id = ''
  ```
* **Payload Sanitation:** The local-only column `is_dirty` is removed from the JSON map before HTTP transmission.
* **Confirmation:** Upon receiving HTTP 200 from FastAPI, local rows are updated with `'is_dirty': 0`.

#### Tombstone Deletion Protocol (`deleted_records`)
To prevent a client that deleted an entity from pulling it back down from the cloud on the next sync:
1. When `delete...()` is called, the entity row is dropped from SQLite, and a tombstone row is inserted into `deleted_records`:
   ```sql
   INSERT INTO deleted_records (table_name, record_id, offline_id, entity_name, deleted_at)
   VALUES (?, ?, ?, ?, ?)
   ```
2. **Pushed First:** Before pushing any creates or updates, `SyncService` transmits all active tombstones to `POST /sync/delete/{table_name}`.
3. **Backend Deletion:** In [`sync_router.py:229`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L229), the backend permanently deletes matching rows from MySQL by `offline_id`, `id`, or natural key.
4. **Resurrection Guard:** During cloud pulls, `SyncService` cross-checks incoming cloud records against local `deleted_records`. Any incoming record matching a deleted `offline_id`, server `id`, or natural key is discarded and never resurrected.

---

### 5. Conflict Resolution & Race Condition Behavior

#### Scenario A: Offline Edit on Device A vs Online Edit on Device B
* **Sequence of Events:**
  1. Both devices start with synchronized record `R` (e.g., Product price = ₹100).
  2. Device A goes offline and updates `R` to ₹120 (`is_dirty = 1`).
  3. Device B is online and updates `R` to ₹130, which pushes to cloud MySQL (`R` becomes ₹130 in cloud).
  4. Device A reconnects to internet and initiates sync.
* **Actual Implemented Behavior:**
  1. **Phase 1 (Push):** Device A pushes `R` (price = ₹120) to `POST /sync/push/products`. The server executes `UPDATE products SET price = 120 WHERE offline_id = ...`. The server value becomes ₹120. (Last Write Wins).
  2. **Phase 2 (Pull):** Device A pulls the table. Because Device A just marked its local row clean (`is_dirty = 0`), it receives its own updated price.
* **Verdict:** **Last-Write-Wins (LWW) at the Record Level.** The system does not perform field-level 3-way merges. The last client to successfully transmit its payload overwrites previously written column values.

#### Scenario B: Concurrent Creation of Identical Entities
If two devices independently create an identical entity (e.g. Employee "Ramesh", Product "Coir Fiber", Payment Account "SBI Current") while offline:
* In [`backend/routers/sync_router.py:133-191`](file:///c:/work/SampleApps/ssms_account_manager/backend/routers/sync_router.py#L133-L191), the server executes **Natural Key Matching**:
  * `attendances`: Matches by `(employee_id, DATE(date))`.
  * `accounts`: Matches by `(name, company_id)`.
  * `ratio_configs`: Matches by `(product_id, raw_material_product_id, company_id)`.
  * `unit_configs`: Matches by `(unit_type, unit_name, company_id)`.
  * Named entities (`products`, `job_types`, `product_types`): Matches by `name`.
* **Result:** Rather than generating duplicate database rows with identical names or duplicate attendance entries on the same day, the backend merges the records into the existing row.

---

### 6. Network Reconnection & Background Auto-Sync

```
[ Connectivity Changed / Timer Tick ]
                │
                ▼
      [ Connectivity Check ]
         ├── If Offline: Set SyncStatus.offline ('Offline - No Internet')
         └── If Online:
                │
                ▼
      [ Token Verification ]
         ├── If valid JWT: Proceed to Sync
         └── If offline_token_...:
                │
                ▼
      [ Silent Background Re-Auth ]
      Calls reloginWithSavedCredentials() -> POST /auth/token
         ├── If Success: Upgrade to Cloud JWT -> Execute Sync
         └── If Fail: Set SyncStatus.error ('Auth Required')
```

1. **Connectivity Listener:** `Connectivity().onConnectivityChanged` triggers sync within 1 second of regaining network.
2. **Periodic Polling:** A 30-second recurring timer (`Timer.periodic`) triggers sync to catch modifications committed by other users.
3. **Screen-Level Listeners:** All interactive screens register a listener to `SyncService.dataChangeNotifier`. Whenever fresh cloud records are ingested into SQLite, the notifier increments and the UI re-queries local storage without requiring an application restart.
