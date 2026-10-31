# RBAC Architecture – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Software Architect & Application Security Auditor  
> **Implementation Files:** `backend/rbac.py`, `backend/permission_registry.py`, `backend/routers/role_router.py`, `backend/routers/organisation_router.py`, `frontend/lib/providers/company_provider.dart`, `frontend/lib/screens/admin/role_permission_screen.dart`

---

## 1. Multi-Tenant Role-Based Access Control Hierarchy

The application enforces a 5-tier relational security hierarchy:

```mermaid
graph TD
    User["1. Authenticated User (users table)"] --> UR["2. UserRole Assignment (user_roles table)"]
    Company["Active Operating Company (companies table)"] --> UR
    Org["Parent Organization (organizations table)"] --> Company
    
    UR --> Role["3. Assigned Role (roles table)"]
    Role --> RP["4. Role Permissions (role_permissions table)"]
    Perm["5. Permission Catalog (permissions table)"] --> RP
    
    RP --> EffectiveSet["Effective Permissions Set<String>"]
    EffectiveSet --> FastAPI["Backend require_permission() Guard"]
    EffectiveSet --> FlutterUI["Frontend CustomScaffold & Button Gates"]
```

---

## 2. Four Defined Permission Scopes

The system defines 4 access tiers based on administrative scope:

| Scope Level | Role Scope String | Administrative Privileges | Operating Boundaries |
| :--- | :--- | :--- | :--- |
| **System** | `system` | Full universal root access (`*:*`) across all tenants. | Bypasses company ID checks; manages organizations, system settings, global users. |
| **Organisation**| `organisation` | Full administrative control across all companies under an organization. | Inherits company permissions for every company where `company.organization_id == user.organization_id`. |
| **Company** | `company` | Granular operational permissions restricted to a single company. | Strictly bounded by `company_id`. Cannot inspect or mutate peer company records. |
| **Read Only** | `read_only` / `viewer`| Inspection privileges across assigned company screens (`*:view`, `*:read`). | **Strict Mutation Lockout:** Prohibited from executing state-changing operations (`POST`, `PUT`, `DELETE`). |

---

## 3. The Central Permission Registry (`backend/permission_registry.py`)

The application defines a single source of truth for all protected processes in `backend/permission_registry.py`.

### A. Permission Definition Dataclass (`PermissionDef`)
```python
@dataclass(frozen=True)
class PermissionDef:
    code: str             # e.g., 'hr.employees.create', 'purchases.edit'
    name: str             # e.g., 'Add Employee', 'Edit Purchase'
    module: str           # e.g., 'hr', 'purchases', 'inventory', 'sales', 'ledger'
    screen: str           # Target UI screen (e.g., 'Employees', 'Purchases List')
    tab_name: str         # Target tab name
    action: str           # Normalized action ('create', 'read', 'update', 'delete', 'manage')
    description: str      # Non-technical explanation for business administrators
    scope: str = "company"
    is_active: bool = True
    category: Optional[str] = None
```

### B. Catalog Coverage (236 Master Permissions)
The catalog covers 8 business modules plus System Administration:
1. **HR & Payroll:** Directory, Attendance calendar, Hourly/Daily wage rules, Piece-rate job work, Batch payroll calculation and disbursement (32 permissions).
2. **Purchases:** Intake entry, weighbridge receipts, vendor payments, purchase cancellation (18 permissions).
3. **Sales & Billing:** Customer records, commercial invoicing, GST tax calculation, dispatch verification (24 permissions).
4. **Inventory & Manufacturing:** Product catalog, units, production logs, stock adjustments, conversion ratios (28 permissions).
5. **Assets & Machinery:** Fleet vehicles, fitness renewals, machinery directories, maintenance logs, spare parts (36 permissions).
6. **Accounts & Daily Ledger:** Chart of accounts, journal transactions, cash book, bank reconciliations (22 permissions).
7. **System Administration:** User provisioning, role configuration, company settings, audit log review (38 permissions).
8. **Integrated Lookups:** Individual `view`, `add`, `edit`, `delete` permissions for every dropdown lookup (38 permissions).

### C. Idempotent Startup Synchronization (`sync_permissions`)
During application startup, `permission_registry.sync_permissions(db)` evaluates the database against `MASTER_PERMISSIONS`:
- Inserts newly introduced permissions without affecting existing database assignments.
- Updates metadata (labels, descriptions, screen associations) in-place.
- Preserves existing `role_permissions` associations.

---

## 4. Backend Enforcement Engine (`backend/rbac.py`)

Access control is implemented in `RBACService` using the **Deny-by-Default** pattern:

### A. Resolution Flow (`get_user_effective_permissions`)
```python
def get_user_effective_permissions(registry_db: Session, user_id: int, company_id: int) -> Set[str]:
```
1. Verifies user account is active (`is_active == True` and `status == 'Active'`).
2. **SuperAdmin Fast-Path:** If `user.is_global_admin` or user is username `admin`, returns all database permissions or universal wildcard `*:*`.
3. Validates target company is active and not suspended.
4. Queries active `user_roles` matching `user_id` and `company_id`.
5. If no direct company role exists, checks if user holds an `organisation`-scoped role matching `company.organization_id`.
6. Queries `role_permissions` linked to the resolved `role_id`.
7. Returns normalized permission keys (`module:action`, `permission_code`, `module.page:action`).

### B. Action Normalization & Semantic Mapping
To prevent syntax mismatches between frontend calls and backend definitions, `RBACService.has_permission()` performs semantic alias expansion:
- **Read/View:** `read`, `view`, `list`, `export`, `print`
- **Create/Add:** `create`, `add`
- **Update/Edit:** `update`, `edit`, `change`
- **Delete/Remove:** `delete`, `remove`, `cancel`

### C. Strict Read-Only Lockout
If a user holds a `ReadOnly` or `Viewer` role, `RBACService.is_read_only_user()` intercepts the evaluation:
```python
READ_ONLY_ALLOWED_ACTIONS = {"read", "view", "list", "export", "print", "download", "details_view", "preview"}
if cls.is_read_only_user(registry_db, user, company_id):
    if act not in READ_ONLY_ALLOWED_ACTIONS:
        return False # Strictly denies POST, PUT, DELETE even if wildcard *:* is present
```

### D. Endpoint Dependency Injection (`require_permission`)
FastAPI endpoints declare authorization requirements via Python dependencies:
```python
@router.post("/employees", dependencies=[Depends(require_permission("hr", "create"))])
def create_employee(...):
```

---

## 5. Multi-Tenant Context & Header Handling (`auth.py`)

Tenant isolation relies on the `X-Company-Id` HTTP header via `auth.get_current_company_id`:
```python
def get_current_company_id(
    x_company_id: Optional[int] = Header(None),
    current_user: models.User = Depends(get_current_user),
    db: Session = Depends(database.get_db)
):
```
1. Resolves `target_id = x_company_id or current_user.company_id or 1`.
2. Validates company existence and `Active` status.
3. Checks if `current_user` is authorized for `target_id` (via SuperAdmin status, direct `user_roles` assignment, or organization-level role).
4. If unauthorized, raises `HTTP 403 Forbidden: User not authorized for company`.

---

## 6. Frontend RBAC Integration & UI Gates

### A. Client-Side State (`CompanyProvider`)
Upon login and company switching, `CompanyProvider` fetches the user's effective permissions for the selected company via `/auth/user-effective-permissions` or computes them from role assignments.
The resulting `Set<String>` is cached in memory.

### B. Navigation & Button Gating
1. **Screen Gates (`CustomScaffold`):** Renders `AccessDeniedScreen` if `!company.hasPermission(module, action)`.
2. **Action Buttons:** "Add Employee", "Record Payment", "Delete Invoice" buttons evaluate `hasPermission` to hide or disable the control.
3. **Lookup Management UI (`RolePermissionScreen`):**
   - Displays permissions grouped under their actual parent module (e.g. *HR & Payroll $\rightarrow$ Employee $\rightarrow$ Department Lookup*).
   - Features horizontal section scrolling with left/right navigation arrows.
   - Includes **"Load Default Permissions"** popup button allowing administrators to reset permissions based on user access levels (`System`, `Organisation`, `Company`, `Read Only`).

---

## 7. RBAC Architectural Inconsistencies & Security Vulnerabilities

1. **Direct MySQL Connection Bypasses Backend RBAC:** Because the Flutter mobile client executes raw SQL via `DatabaseHelper` for Assets, Machinery, and the Daily Ledger, **backend `require_permission` guards are bypassed for those modules**. The client application alone enforces UI visibility; a modified client or extracted connection pool could read and mutate asset tables directly in the database.
2. **Permission Database vs Code Registry Divergence:** The live database backup contains 35 permissions, whereas `permission_registry.py` defines 236 permissions. The startup synchronization must run against the database to update production table records.
3. **Hardcoded User ID Fast-Paths in `auth.py`:** Line 159 of `auth.py` contains hardcoded user ID checks:
   ```python
   if getattr(current_user, "id", None) in (1, 16, 101):
       return target_id
   ```
   Hardcoded user IDs represent a security risk and should be replaced by database-driven role checks.

