# Phase 2: Backend Enforcement & Security Specification

This specification outlines the technical implementation for securing all backend endpoints in FastAPI, refactoring the RBAC service in `backend/rbac.py`, eliminating legacy fallback bridges, and preventing parameter tampering.

---

## 1. Clean RBAC Engine Specification (`backend/rbac.py`)

### 1.1 Architecture & Flow

```mermaid
sequenceDiagram
    participant Client
    participant Router as FastAPI Router
    participant RBAC as RBACService
    participant Cache as In-Memory Permissions Cache
    participant DB as SQLite / PostgreSQL

    Client->>Router: HTTP Request + Bearer JWT
    Router->>RBAC: require_permission("hr.payroll.disburse")
    RBAC->>Cache: Check cached permissions for user_id
    alt Cache Hit
        Cache-->>RBAC: Set[permission_codes]
    else Cache Miss
        RBAC->>DB: Query user roles & role_permissions
        DB-->>RBAC: Permission Records
        RBAC->>Cache: Store Set[permission_codes] (TTL 300s)
    end
    alt Permission Exists or User is SuperAdmin
        RBAC-->>Router: Authorized (Proceed)
        Router-->>Client: 200 OK + Payload
    else Permission Absent
        RBAC-->>Router: HTTPException(403, "Permission Denied: hr.payroll.disburse")
        Router-->>Client: 403 Forbidden
    end
```

### 1.2 Eliminating Legacy Fallback String Manipulation
The current `backend/rbac.py` contains lines 275-320 that disassemble string codes like `hr.employees.view` $\rightarrow$ `hr.read`. 
- **Specification**: Completely remove this fallback bridge.
- The RBAC evaluator performs a strict, $O(1)$ set membership test:
  ```python
  if required_permission not in user_permissions:
      raise HTTPException(
          status_code=status.HTTP_403_FORBIDDEN,
          detail=f"Access denied: Missing required permission '{required_permission}'"
      )
  ```

### 1.3 High-Performance Permission Caching
To prevent hundreds of redundant database queries per minute:
```python
# In-memory LRU or dictionary cache
_USER_PERMISSIONS_CACHE: Dict[int, Set[str]] = {}

def get_user_permissions(user_id: int, db: Session) -> Set[str]:
    if user_id in _USER_PERMISSIONS_CACHE:
        return _USER_PERMISSIONS_CACHE[user_id]
    
    # Query database and cache
    permissions = load_permissions_from_db(user_id, db)
    _USER_PERMISSIONS_CACHE[user_id] = permissions
    return permissions

def invalidate_permissions_cache(role_id: Optional[int] = None):
    """Flushes cache when roles or permissions are updated."""
    _USER_PERMISSIONS_CACHE.clear()
```

---

## 2. Hardening Unprotected Routers

### 2.1 Securing `backend/routers/config_router.py`
Currently, measurement units, conversion ratios, and lookup tables are publicly exposed.
- **Specification**:
  - Add `current_user: User = Depends(get_current_user)` to all routes.
  - Gated by permissions:
    - `GET /config/units`, `GET /config/ratios`, `GET /config/lookups/*` $\rightarrow$ Authenticated session (all authenticated users can read).
    - `POST /config/units`, `POST /config/ratios`, `POST /config/lookups/*` $\rightarrow$ `@require_permission("settings.lookups.manage")`.

### 2.2 Securing `backend/routers/document_router.py`
Currently, asset document upload and deletion endpoints lack user auth.
- **Specification**:
  - `POST /documents/upload` $\rightarrow$ `@require_permission("assets.documents.manage")`.
  - `DELETE /documents/{id}` $\rightarrow$ `@require_permission("assets.documents.manage")`.
  - Validate that the uploaded document's asset belongs to the active `current_user.company_id`.

### 2.3 Router-by-Router Permission Map

| Router File | Endpoint Group | Required New Permission |
|---|---|---|
| `hr_router.py` | Employee List / Details | `hr.employees.view` |
| `hr_router.py` | Add / Edit / Delete Employee | `hr.employees.create`, `edit`, `delete` |
| `hr_router.py` | Daily Attendance | `hr.attendance.view`, `hr.attendance.mark` |
| `hr_router.py` | Piece-rate Job Work | `hr.job_work.manage` |
| `hr_router.py` | Salary Advances | `hr.advances.manage` |
| `hr_router.py` | Payroll Calculation | `hr.payroll.calculate` |
| `hr_router.py` | Payroll Disbursement | `hr.payroll.disburse` |
| `purchases_router.py` | Vendor Directory & Management | `purchases.vendors.view`, `manage` |
| `purchases_router.py` | Raw Husk Purchases | `purchases.orders.view`, `create`, `edit`, `delete` |
| `sales_router.py` | Customers Directory | `sales.customers.view`, `manage` |
| `sales_router.py` | Invoicing & Collections | `sales.invoices.view`, `create`, `sales.receipts.collect` |
| `inventory_router.py` | Warehouse Stocks & Movements | `inventory.stock.view`, `inventory.movements.view` |
| `production_router.py` | Daily Processing & Yields | `production.logs.view`, `production.logs.create`, `edit` |
| `asset_router.py` | Asset Register | `assets.registry.view`, `create`, `edit`, `delete` |
| `asset_config_router.py`| Dynamic Category Schema | `assets.config.manage` |
| `asset_maintenance_router.py`| Maintenance Logs & Bills | `assets.maintenance.view`, `create`, `edit`, `pay` |
| `ledger_router.py` | Daily Ledger & Vouchers | `ledger.daily.view`, `ledger.vouchers.create`, `edit` |
| `ledger_router.py` | Payment Accounts Master | `ledger.accounts.view`, `ledger.accounts.manage` |
| `company_router.py` | Mill Companies Management | `settings.companies.view`, `create`, `manage` |
| `role_router.py` | RBAC Matrix Management | `settings.roles.view`, `settings.roles.manage` |

---

## 3. Parameter Tampering & Multi-Tenant Prevention

To prevent users from modifying records belonging to other companies by changing `company_id` in request payloads:
```python
# Multi-tenant security pattern in all update/create endpoints:
if current_user.role != "SuperAdmin":
    # Enforce caller's company context
    data.company_id = current_user.company_id
```
All queries will include `.filter(Model.company_id == current_user.company_id)` unless the user holds global `SuperAdmin` or multi-company `CEO` credentials.
