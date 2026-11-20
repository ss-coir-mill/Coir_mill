# Permission Security & Backend Enforcement Audit

This document provides a technical security evaluation of how authorization, role checks, and permission gates are enforced in the FastAPI backend, comparing backend guarantees against frontend UI visibility.

---

## 1. Backend Authorization Architecture

The application implements three competing authorization patterns in backend routers:

```mermaid
graph TD
    REQ[Client API Request] --> R1{Endpoint Route Gate}
    R1 -->|Pattern A: Granular RBAC Dependency| G1["@require_permission('...')<br/>(Only 45 of 198 endpoints)"]
    R1 -->|Pattern B: Role String Check| G2["if current_user.role == 'SuperAdmin':<br/>(Ad-hoc role checks)"]
    R1 -->|Pattern C: Authentication Only| G3["get_current_user<br/>(No permission check: 100+ endpoints)"]
    R1 -->|Pattern D: Completely Public| G4["No Auth Dependency<br/>(Config & Document endpoints)"]

    G1 --> EXEC[Execute Business Logic]
    G2 --> EXEC
    G3 --> EXEC
    G4 --> EXEC
```

---

## 2. Quantitative Enforcement Breakdown

Across all **198 API endpoints** scanned in `backend/routers/*.py`:

| Authorization Category | Count | Percentage | Assessment |
|---|:---:|:---:|---|
| **Explicit Granular RBAC** (`require_permission`) | 45 | 22.7% |  Properly gated by permission key. |
| **Authentication Only** (`get_current_user`) | 125 | 63.1% | ⚠️ Vulnerable to horizontal/vertical privilege escalation. |
| **Inline Hardcoded Role Checks** (`role == 'SuperAdmin'`) | 18 | 9.1% | ⚠️ Fragile; bypasses configured role permissions. |
| **No Authentication Dependency** (Publicly Exposed) | 10 | 5.1% | ❌ Critical security vulnerability. |
| **Total Endpoints** | **198** | **100%** |  |

---

## 3. High-Risk Security Findings

### 3.1 Critical Unauthenticated Endpoints (No JWT Validation)
The following endpoints in `backend/routers/config_router.py` and `backend/routers/document_router.py` execute without any `Depends(get_current_user)` or security dependency:

1. **`POST /config/units`**: Allows anyone on the network to insert arbitrary measurement units.
2. **`POST /config/ratios`**: Allows anyone to insert or modify unit conversion ratios, corrupting inventory valuation.
3. **`GET /config/lookups/{category}` & `POST /config/lookups/{category}`**: Unauthenticated read and write access to all system dropdown lookup tables.
4. **`POST /documents/upload`**: Allows unauthenticated multipart file uploads directly to the server's storage directory.
5. **`DELETE /documents/{id}`**: Allows unauthenticated deletion of asset compliance documents.

### 3.2 Frontend Hiding vs. Backend Permissiveness (Bypass Vector)
In Flutter, buttons such as "Delete Employee", "Disburse Salary", or "Add Voucher" are frequently wrapped in permission checks:
```dart
// Frontend UI check
if (hasPermission('hr.employees.delete')) {
  DeleteButton();
}
```
However, in backend routers where `@require_permission` is absent (such as several endpoints in `production_router.py`, `asset_config_router.py`, and `sync_router.py`), a malicious or curious user can simply issue a direct `curl` or Postman request with any valid user JWT token and successfully execute the restricted operation.

### 3.3 Parameter Tampering & Horizontal Scoping Gaps
In several `POST` and `PUT` endpoints:
- The request body accepts a `company_id` integer payload.
- If the endpoint does not strictly validate that `payload.company_id == current_user.company_id`, a company administrator in Mill 1 can modify records belonging to Mill 2 by manipulating the JSON body.

### 3.4 Hardcoded Role Strings vs. RBAC Engine
In multiple router endpoints:
```python
# Anti-pattern in routers
if current_user.role not in ["SuperAdmin", "Admin", "CEO"]:
    raise HTTPException(status_code=403, detail="Forbidden")
```
- **Why this is problematic**:
  - It bypasses the entire dynamic role-permission database table.
  - If a company creates a custom role called "Financial Auditor" and grants it read permissions, this hardcoded check still blocks them because their role string is not in the hardcoded list.
  - Role names are case-sensitive and fragile against renaming.

---

## 4. Backend RBAC Implementation Evaluation

### 4.1 Inefficient Permission Querying
In `backend/rbac.py`:
- For every HTTP request entering an endpoint decorated with `@require_permission`, the system runs a database query joining `users`, `roles`, and `role_permissions` to fetch the complete set of user permission codes.
- **Performance Impact**: Under concurrent loads, this results in hundreds of repetitive SQL queries per minute.
- **Remediation**: Cache active user permissions in memory (e.g., Redis or in-memory LRU cache keyed by `user_id` and role update timestamp), or embed validated permission claims in the signed JWT token.

### 4.2 SuperAdmin Bypass Rule
The backend currently enforces:
```python
if current_user.role == "SuperAdmin":
    return True
```
- This is standard and ensures system administrators are never locked out.
- However, for audit and compliance logging, actions performed by SuperAdmin should still log the specific permission bypassed.

---

## 5. Security Recommendations for Redesign

1. **Enforce Deny-by-Default Architecture**:
   - Establish a global FastAPI middleware or router-level policy requiring every non-auth endpoint to declare an explicit permission requirement.
2. **Eliminate All Hardcoded Role Checks**:
   - Replace every `if current_user.role == '...'` with granular capability checks: `require_permission('...')`.
3. **Mandatory Authentication on Master Config**:
   - Add `Depends(get_current_user)` to all endpoints in `config_router.py` and `document_router.py`.
4. **Tenant ID Injection**:
   - Never trust `company_id` from the client request body. Always overwrite `payload.company_id = current_user.company_id` on the server side (unless the caller is an authorized Organization Admin or SuperAdmin).
