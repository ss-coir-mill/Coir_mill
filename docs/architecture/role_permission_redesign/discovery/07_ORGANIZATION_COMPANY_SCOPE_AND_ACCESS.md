# Multi-Tenant Architecture: Organization & Company Scoping

This document details the multi-tenant hierarchy, data scoping mechanisms, isolation rules, and tenancy leakage risks identified in **SS Coir Account Manager**.

---

## 1. Multi-Tenant Hierarchy

The application models a 3-tier organizational hierarchy:

```mermaid
graph TD
    SYS[Tier 1: Global / System Level] -->|Manages all Tenants| ORG1[Tier 2: Organisation A<br/>Enterprise Entity]
    SYS -->|Manages all Tenants| ORG2[Tier 2: Organisation B<br/>Enterprise Entity]
    ORG1 -->|Owns Multiple Mills| COM1[Tier 3: Company 1<br/>Coir Mill Branch]
    ORG1 -->|Owns Multiple Mills| COM2[Tier 3: Company 2<br/>Pith Block Factory]
    ORG2 -->|Owns Multiple Mills| COM3[Tier 3: Company 3<br/>Yarn Processing Unit]
```

### 1.1 Tenant Definitions:
1. **Tier 1: Global / System Level (`SuperAdmin`)**:
   - Holds access across all organizations and companies.
   - Can provision new Organizations, assign Organization Admins, and monitor global database health.
2. **Tier 2: Organization Level (`CEO`, `OrgAdmin`)**:
   - Represents the parent commercial enterprise or conglomerate (e.g., "SS Coir Mills Group").
   - Owns multiple operational companies/mills.
   - Users at this level have visibility into all child companies belonging exclusively to their organization.
3. **Tier 3: Company Level (`Admin`, `Manager`, `Accountant`, `Supervisor`)**:
   - Represents an individual manufacturing mill, warehouse, or retail depot (e.g., "SS Coir Mill - Unit 1 Pollachi").
   - Users at this level must be strictly confined to their active assigned company.
   - Daily ledger balances, inventory stocks, purchases, payroll, and asset registers belong strictly to one company.

---

## 2. User Scoping & Role Bindings

### 2.1 User Scoping Model
In the `users` table:
- `organisation_id` (Nullable Foreign Key to `organisations.id`):
  - If `NULL` and `role == 'SuperAdmin'`: User has global platform scope.
  - If set: User is bound to that organization.
- `company_id` (Nullable Foreign Key to `companies.id`):
  - If `NULL` and `organisation_id` is set: User is an Organization-level user (e.g., CEO) capable of operating across all companies within that organization.
  - If set: User is restricted to that specific company branch.

### 2.2 User-Company Association (`user_companies`)
To allow users to switch between multiple authorized mill branches without changing their credentials, the `user_companies` join table maps `user_id` $\leftrightarrow$ `company_id`.

```mermaid
classDiagram
    class User {
        +int id
        +string username
        +int role_id
        +int organisation_id
        +int company_id
    }
    class Organisation {
        +int id
        +string name
    }
    class Company {
        +int id
        +int organisation_id
        +string name
    }
    class UserCompany {
        +int user_id
        +int company_id
    }
    User --> Organisation : belongs to
    User --> Company : active session
    User --> UserCompany : authorized mills
    Organisation "1" --> "*" Company : owns
```

---

## 3. Database Scoping & Isolation Enforcement

### 3.1 Tenant Filter Implementation
In backend queries, multi-tenancy is enforced through SQL filter clauses on database models. Models carrying company isolation include:
- `PaymentAccount` (`company_id`)
- `GeneralTransaction` (`company_id`)
- `RawMaterialPurchase` (`company_id`)
- `SalesInvoice` (`company_id`)
- `Employee` (`company_id`)
- `Attendance` (`company_id`)
- `UniversalAsset` (`company_id`)
- `InventoryItem` (`company_id`)

### 3.2 Standard Scoping Pattern:
```python
# Standard backend query pattern
query = db.query(Model).filter(Model.company_id == current_user.company_id)
```

For Organization-level executives (CEO, OrgAdmin):
```python
# Executive multi-company query pattern
if current_user.role in ["CEO", "OrgAdmin"] and current_user.company_id is None:
    company_ids = db.query(Company.id).filter(Company.organisation_id == current_user.organisation_id).all()
    query = db.query(Model).filter(Model.company_id.in_(company_ids))
```

---

## 4. Multi-Tenant Vulnerabilities & Leakage Risks Discovered

During the audit, several critical scoping defects and leakage vectors were discovered:

### 4.1 Cross-Organization Company Leakage
- **Defect**: In `company_router.py:get_all_companies`, when an Organization-level user logs in, the query previously fetched all companies from the table without filtering by `current_user.organisation_id`.
- **Symptom**: An OrgAdmin or CEO of Organization A could see and select companies belonging to Organization B on the landing page.
- **Root Cause**: Missing `.filter(Company.organisation_id == current_user.organisation_id)` condition when `current_user.role != 'SuperAdmin'`.

### 4.2 Company Creation Authorization Defect
- **Defect**: The UI blocked Organization Admins from creating new companies on the landing page, allowing only `SuperAdmin` to see the creation action, even when the user held `company.create` permission.
- **Impact**: Organization Admins could not self-provision new mill branches for their enterprise.

### 4.3 Unscoped Master Lookups and Configurations
- **Defect**: Tables such as `lookups`, `lookup_values`, `measurement_units`, and `unit_conversion_ratios` lack both `organisation_id` and `company_id`.
- **Impact**: Master data is shared globally across all tenants. If Organization A deletes or renames a payment mode or measurement unit, it impacts Organization B immediately.

### 4.4 Document Upload Isolation
- **Defect**: In `document_router.py`, file uploads are stored in a flat disk directory based on `asset_id` without verifying whether the asset belongs to the caller's company.
- **Risk**: An authenticated user in Company A can upload, view, or delete documents attached to assets owned by Company B by guessing the integer `asset_id`.

---

## 5. Architectural Recommendations for Scoping

1. **Mandatory Tenant Context Middleware**:
   Implement a FastAPI dependency (`get_tenant_context`) that resolves:
   - `tenant.is_superadmin`: Full system bypass.
   - `tenant.organisation_id`: Scoped enterprise boundary.
   - `tenant.active_company_id`: Scoped operational company branch.
2. **Automatic Query Filtering**:
   Utilize SQLAlchemy execution hooks or helper query builders that automatically apply `.filter(Model.company_id == tenant.active_company_id)` on all domain entities.
3. **Lookup Scoping**:
   Add an optional `organisation_id` column to `lookups` and `lookup_values` so organizations can define custom dropdown values without polluting global defaults.
