# Phase 2.1: Role Scope & Authority Rules

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Architecture Correction & Validation  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Scope Hierarchy & Tenancy Architecture

The application enforces a strict 4-tier authority hierarchy governing data isolation, operational reach, and administrative power:

```mermaid
graph TD
    subgraph Tier_1 [Tier 1: System Level Authority]
        SA[SuperAdmin<br/>Global Platform Owner]
    end

    subgraph Tier_2 [Tier 2: Organisation Level Authority]
        CEO[CEO / OrgAdmin<br/>Multi-Mill Enterprise Owner]
    end

    subgraph Tier_3 [Tier 3: Company Level Authority]
        ADM[Admin: Single Mill General Manager]
        ACC[Accountant: Cashier & Financial Controller]
        MGR[Manager: Operations & Supply Chain]
        SUP[Supervisor: Shift Foreman & Muster Roll]
        WRK[Worker: Kiosk Self-Service]
    end

    subgraph Tier_4 [Tier 4: Read Only / Compliance Authority]
        AUD[Auditor / Inspector: View & Export Only]
    end

    SA -->|Provisions & Governs| CEO
    CEO -->|Provisions Companies & Oversees| ADM
    ADM --> ACC & MGR & SUP & WRK
    CEO -.->|Audit Inspection| AUD
    ADM -.->|Audit Inspection| AUD
```

---

## 2. Scope Level Definitions & Access Boundaries

### 2.1 Tier 1: System Level Authority (`scope: system`)
- **Primary Role**: `SuperAdmin`
- **Data Reach**: Unrestricted across all organizations and all companies in the multi-tenant database.
- **Allowed Capabilities**:
  - Provisioning new enterprise Organizations (`settings.organisation.manage`).
  - Restoring database snapshots (`system.database.restore`).
  - Managing platform-wide master configuration and viewing global audit logs.
- **Role Management Authority**: Can create, modify, or delete any role at any scope (System, Organisation, or Company). Can assign any role to any user.

### 2.2 Tier 2: Organisation Level Authority (`scope: organisation`)
- **Primary Roles**: `CEO`, `OrgAdmin`, `Owner`
- **Data Reach**: Confined strictly to **one enterprise organization** (`User.organization_id == target_org`), but has authority across **all mill companies** owned by that organization.
- **Cross-Company Mechanics**:
  - The user's active session can switch between any child company belonging to their organization.
  - Multi-company queries aggregate financial and operational records using SQL:
    ```sql
    WHERE company_id IN (SELECT id FROM companies WHERE organization_id = :user_org_id)
    ```
- **Allowed Capabilities**:
  - Provisioning new mill companies/factories (`settings.companies.create`).
  - Editing enterprise-wide profile and billing defaults (`settings.organisation.manage`).
  - Reviewing cross-company executive dashboards, consolidated financial ledgers, and audit logs.
  - Disbursing major financial allocations (salary disbursements, vendor payments).
- **Role Management Authority**:
  - Can assign Company-level roles (`Admin`, `Accountant`, `Manager`, `Supervisor`) to users within their organization.
  - Cannot create or modify System-scoped roles. Cannot assign `SuperAdmin`.

### 2.3 Tier 3: Company Level Authority (`scope: company`)
- **Primary Roles**: `Admin`, `Accountant`, `Manager`, `Supervisor`, `Worker`
- **Data Reach**: Strictly confined to **one single operating company / mill branch** (`UserRole.company_id == active_company_id`).
- **Isolation Guarantee**:
  - Users have zero visibility into other mills, even those owned by the same parent organization.
  - All queries are automatically filtered by:
    ```sql
    WHERE company_id = :active_company_id
    ```
- **Role Management Authority**:
  - Mill `Admin` can assign Company-level roles to staff within their active mill via `settings.users.assign_role`.
  - Mill `Admin` cannot modify role permissions (`settings.roles.manage` is denied).
  - `Accountant`, `Manager`, `Supervisor`, and `Worker` have zero user or role management authority.

### 2.4 Tier 4: Read Only / Compliance Authority (`scope: read_only`)
- **Primary Role**: `Auditor` / `ReadOnly`
- **Data Reach**: Configurable at either Company level (single mill audit) or Organisation level (multi-mill group audit).
- **Strict Read-Only Enforcement Guarantee**:
  - The role contains **0 create, 0 edit, 0 delete, 0 disburse, 0 manage** permissions.
  - Backend enforcement: Deny-by-default. Every POST/PUT/DELETE endpoint rejects the request with HTTP 403.
  - Frontend enforcement: Flutter UI disables or hides all submit, edit, delete, and payment buttons when evaluating `hasPermission(...)`.

---

## 3. Delegation & Role Creation Boundaries

To prevent unauthorized privilege escalation, the following boundary rules are strictly enforced:

```mermaid
flowchart TD
    subgraph Delegation_Rules [Role Delegation Restrictions]
        R1[Rule 1: No Upward Assignment<br/>A user cannot assign a role with higher scope than their own.]
        R2[Rule 2: No Self-Role Elevation<br/>A user cannot edit or assign their own role.]
        R3[Rule 3: Company Boundary Lock<br/>A company admin can only assign roles within their active mill.]
        R4[Rule 4: System Role Immutability<br/>System roles cannot be altered by organization or company admins.]
    end
```

### 3.1 Rules Table:

| Role Creating / Assigning | Permitted Roles to Assign | Prohibited Roles to Assign | Scope Limit of Created User |
|---|---|---|---|
| **SuperAdmin** | Any role (`SuperAdmin`, `CEO`, `Admin`, `Accountant`, etc.) | None | Any Organization, Any Company |
| **CEO / OrgAdmin** | `Admin`, `Accountant`, `Manager`, `Supervisor`, `Auditor`, `Worker` | `SuperAdmin`, `CEO` (unless co-owner) | Confined to own `organization_id` |
| **Admin** | `Accountant`, `Manager`, `Supervisor`, `Auditor`, `Worker` | `SuperAdmin`, `CEO`, `OrgAdmin`, `Admin` | Confined to own `company_id` |
| **Accountant / Manager** | None | All | Not permitted to manage users |

---

## 4. Elimination of Role-String Checks in Code

### 4.1 The Security Hazard of Role-String Checks
Currently, several routers contain legacy checks such as:
```python
# ANTI-PATTERN: DO NOT USE
if current_user.role not in ["SuperAdmin", "Admin", "CEO"]:
    raise HTTPException(403, "Forbidden")
```
- **Why this fails**:
  1. It bypasses the database `permissions` and `role_permissions` tables entirely.
  2. If an enterprise creates a custom role (e.g., "Plant Controller"), that role is blocked even if granted the appropriate permissions.
  3. Renaming a role or localizing role names breaks authorization.

### 4.2 Approved Capability-Based Enforcement Pattern
All authorization must evaluate **discrete capability keys** via `@require_permission(...)`:
```python
# AUTHORITATIVE PATTERN: Capability-Based RBAC
@router.post("/companies/", response_model=CompanyOut)
def create_company(
    payload: CompanyCreate,
    current_user: User = Depends(get_current_user),
    _: None = Depends(require_permission("settings.companies.create")),
    db: Session = Depends(get_db)
):
    # Enforce multi-tenant scope boundary in business logic:
    if not current_user.is_global_admin:
        payload.organization_id = current_user.organization_id
    return company_service.create(db, payload)
```

---

## 5. Multi-Tenant Scoping Enforcement in Backend & Frontend

### 5.1 Backend Scoping Dependency
Every domain query must resolve company and organization scope through a standard `TenantContext`:
```python
class TenantContext:
    def __init__(self, user: User, active_company_id: Optional[int]):
        self.user = user
        self.is_system = user.is_global_admin or user.role == "SuperAdmin"
        self.organization_id = user.organization_id
        self.active_company_id = active_company_id
```

### 5.2 Query Scoping Rules:
1. **System Scope (`is_system == True`)**:
   - Queries omit company and organization filters unless explicitly requested by the admin.
2. **Organisation Scope (`active_company_id is None` or multi-company role)**:
   - Queries apply:
     ```python
     query = query.filter(Model.company_id.in_(
         db.query(Company.id).filter(Company.organization_id == context.organization_id)
     ))
     ```
3. **Company Scope (`active_company_id is not None`)**:
   - Queries apply:
     ```python
     query = query.filter(Model.company_id == context.active_company_id)
     ```
   - On write operations, `payload.company_id` is overwritten with `context.active_company_id` to prevent payload tampering.
