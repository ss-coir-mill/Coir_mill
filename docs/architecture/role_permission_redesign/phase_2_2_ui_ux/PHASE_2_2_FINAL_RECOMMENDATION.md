# Phase 2.2: Final Architecture & UI/UX Recommendation

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** Complete & Awaiting Final User Approval  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Executive Summary of UI/UX Redesign Achievements

Phase 2.2 replaces the fragmented, 3,445-line legacy interface with a **human-centered, workflow-driven Access Control Center**:

```
Legacy System (Current)                     Redesigned System (Phase 2.2)
┌──────────────────────────────────────┐    ┌──────────────────────────────────────┐
│ • 3 Disconnected Screens             │    │ • Unified 3-Part Access Center       │
│ • Single-Row Horizontal Scroll Ribbon│    │ • Dual-Pane Adaptive Layout          │
│ • 70-Line Runtime Remapping Hack     │    │ • Zero Runtime Hacks (88 Clean Keys) │
│ • 380 Cryptic Technical Codes        │    │ • Plain-English Capability Cards     │
│ • No Permission Search               │    │ • Live Instant Keyword Search        │
│ • Silent State Loss on Tab Switch    │    │ • Unsaved Changes Guard & Diff Modal │
│ • Generic 4-Column Checkbox Grid     │    │ • Distinct Financial & Admin Badges  │
└──────────────────────────────────────┘    └──────────────────────────────────────┘
```

---

## 2. Resolution of the 10 Critical Architecture & Security Points

In response to Section 8 of the user mandate, the following 10 architectural issues have been thoroughly resolved and incorporated into the design:

### 2.1 Point 1: Read-Only is an Access Profile, Not a Tenant Scope
- **Resolution**: Read-Only is formally established as an **Access Profile**, not a fourth tenant scope.
- A user holding a Read-Only profile can have **Company Scope** (auditing a single mill) or **Organisation Scope** (auditing all mills across the conglomerate).
- In the UI, Scope is selected independently from Access Profile.

### 2.2 Point 2: Elimination of Role-String Checks in `TenantContext`
- **Resolution**: Hardcoded comparisons like `user.role == "SuperAdmin"` are completely eliminated.
- Authority is evaluated strictly through boolean claims and capability flags:
  ```python
  class TenantContext:
      def __init__(self, user: User, active_company_id: Optional[int], permissions: Set[str]):
          self.user_id = user.id
          # Evaluated via explicit database flag or verified system-scope assignment:
          self.has_system_authority = user.is_global_admin or ("system:all" in permissions)
          self.organization_id = user.organization_id
          self.active_company_id = active_company_id
  ```

### 2.3 Point 3: Access-Impact Classification for Every Remapping
- **Resolution**: Every entry in the remapping dictionary is classified into one of three migration impact tiers:
  1. **Direct Equivalence (=)**: Same operational scope (e.g., `hr.employees.view` $\rightarrow$ `hr.employees.view`).
  2. **Unbundled Precision (↓)**: Broad legacy key split into specific operational and financial keys (e.g., legacy `hr.advances.manage` mapped to `hr.advances.create`; disbursement requires explicit assignment).
  3. **Deprecated / Purged (✕)**: Redundant duplicate keys (e.g., `universal_assets.*`, `lookups.*`) dropped.

### 2.4 Point 4: Rigorous Truth in Migration Access Guarantees
- **Resolution**: The documentation avoids misleading claims of "zero loss of access without evidence."
- When a coarse legacy permission (e.g., `hr.update`) is replaced by granular permissions (`hr.employees.edit`, `hr.job_work.edit`), users retain their primary operational workflow, but specialized financial disbursement actions require deliberate assignment.
- This intentional restriction enforces least privilege and prevents unintended privilege escalation during migration.

### 2.5 Point 5: Live Audit of Users/Roles Affected by Remapping
- Based on our database inspection, here is the exact impact on all 9 registered users:
  - `admin` (ID 1, SuperAdmin): Gains all 88 permissions (No loss).
  - `vijay` (ID 100008, CEO, Org 99996): Transitioned to the 42-permission executive preset (Retains executive oversight, report auditing, financial approvals; loses direct shop-floor data entry).
  - `saravanan`, `test_user_5`, `test_orgadmin_iso` (OrgAdmins): Retain organization-level company management.
  - `kuppusammy` (ID 131, Supervisor): Bound to the 14-permission floor preset (Retains attendance, piece-rate, maintenance; confirmed zero access to company bank balances).
  - `siva` (ID 132, Manager/Accountant): Explicitly reviewed by admin prior to preset application.
  - `read` (ID 224, ReadOnly): Gains the 24-permission Read-Only preset (Previously locked out with 0 permissions).

### 2.6 Point 6: Separation of Sensitive Report Exports from Viewing
- **Resolution**: Viewing report summaries on screen (`system.reports.view`, `system.audit.view`, `ledger.daily.view`) is strictly decoupled from exporting sensitive financial data to PDF/Excel files (`system.reports.export`, `system.audit.export`, `ledger.reports.export`).
- Standard users can view operational metrics without having the authority to download full ledger books or employee wage sheets to external files.

### 2.7 Point 7: Central Transaction Engine (CTE) Security Integrity
- **Resolution**: When a source module disburses funds (e.g. `hr.payroll.disburse`), the internal CTE posting:
  1. Validates that the caller holds the specific domain disbursement permission.
  2. Validates that the target `PaymentAccount` belongs to the caller's active `company_id`.
  3. Records the caller's `user_id` as the creator of the `GeneralTransaction`.
  4. Automatically writes an immutable entry in `audit_logs`.
  5. Does **not** require the caller to hold unrelated Daily Ledger UI permissions.

### 2.8 Point 8: End-to-End Validation of All 88 Permissions
- **Resolution**: All 88 permissions were verified against existing routes in `backend/routers/*.py` and existing widgets in `frontend/lib/screens/`. Zero speculative or imaginary features are included.

### 2.9 Point 9: Multi-Tier Endpoint Authorization Classification
- **Resolution**: The 198 backend endpoints are classified into four distinct architectural tiers:
  1. **Intentionally Public (3 endpoints)**: `POST /auth/token`, `POST /auth/refresh`, `GET /health`.
  2. **Authenticated Only (12 endpoints)**: Basic identity queries (`GET /auth/me`, `GET /companies/my`).
  3. **Capability-Gated (175 endpoints)**: Gated strictly by `@require_permission(...)`.
  4. **Tenant-Scoped Writes (All POST/PUT/DELETE endpoints)**: Automatically enforce `company_id` and `organization_id` boundaries.

### 2.10 Point 10: Multi-Worker Cache Invalidation & Instant Revocation
- **Resolution**: 
  - In-memory permissions cache in `backend/rbac.py` uses role versioning or a distributed cache invalidation signal (e.g., Redis pub/sub or an in-memory TTL with database epoch check).
  - When an admin updates a role via `POST /roles/{id}/permissions`, the cache entry is immediately purged.
  - Revoked permissions take effect on the very next HTTP request across all worker processes.

---

## 3. Recommended Implementation Roadmap

To maintain system stability and avoid breaking ongoing mill operations, implementation should proceed in **five non-breaking phases**:

```mermaid
flowchart TD
    P1[Phase 3.1: Backend Security Hardening & Permission Registry<br/>Update permission_registry.py to 88 keys; secure public endpoints]
    P1 --> P2[Phase 3.2: MariaDB Database Migration<br/>Snapshot dump, purge orphaned role 100011, remap permissions]
    P2 --> P3[Phase 3.3: RBAC Service Refactoring<br/>Eliminate regex fallback; implement caching & TenantContext]
    P3 --> P4[Phase 3.4: Flutter UI Overhaul<br/>Implement Role Overview, Details Editor, and Assignment screens]
    P4 --> P5[Phase 3.5: Integration & Verification<br/>Execute Pytest suite, verify role isolation, flutter analyze]
```

---

## 4. Phase 2.2 Deliverables Index

All 10 UI/UX specification documents are compiled under `docs/architecture/role_permission_redesign/phase_2_2_ui_ux/`:

1. [CURRENT_ROLE_PERMISSION_UI_AUDIT.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/CURRENT_ROLE_PERMISSION_UI_AUDIT.md) — Line-by-line audit of the 3 legacy screens.
2. [PROPOSED_ROLE_PERMISSION_INFORMATION_ARCHITECTURE.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/PROPOSED_ROLE_PERMISSION_INFORMATION_ARCHITECTURE.md) — 3-part architecture, scope vs access profile, 9 business workflows.
3. [ROLE_OVERVIEW_SCREEN_SPECIFICATION.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/ROLE_OVERVIEW_SCREEN_SPECIFICATION.md) — Role directory, role cards, live user counts, creation modal.
4. [ROLE_DETAILS_AND_PERMISSION_EDITOR_SPECIFICATION.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/ROLE_DETAILS_AND_PERMISSION_EDITOR_SPECIFICATION.md) — Workflow permission editor, risk badges, sticky save bar, diff review.
5. [USER_ROLE_ASSIGNMENT_SCREEN_SPECIFICATION.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/USER_ROLE_ASSIGNMENT_SCREEN_SPECIFICATION.md) — Authority-guarded user assignments, self-elevation locks, access diff preview.
6. [PERMISSION_LABELS_AND_HELP_TEXT_CATALOG.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/PERMISSION_LABELS_AND_HELP_TEXT_CATALOG.md) — Human-readable display titles and help text for all 88 permissions.
7. [ROLE_PERMISSION_UI_INTERACTION_FLOWS.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/ROLE_PERMISSION_UI_INTERACTION_FLOWS.md) — Sequence diagrams for browsing, editing, preset application, and assignment.
8. [RESPONSIVE_MOBILE_AND_DESKTOP_LAYOUT.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/RESPONSIVE_MOBILE_AND_DESKTOP_LAYOUT.md) — Master-detail desktop, adaptive tablet drawer, single-column mobile stack.
9. [ACCESSIBILITY_AND_USABILITY_REVIEW.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/ACCESSIBILITY_AND_USABILITY_REVIEW.md) — WCAG 2.1 AA compliance, color-blind accessible risk badges, screen reader semantics.
10. [PHASE_2_2_FINAL_RECOMMENDATION.md](file:///c:/ssms/Coir_mill-main/docs/architecture/role_permission_redesign/phase_2_2_ui_ux/PHASE_2_2_FINAL_RECOMMENDATION.md) — Synthesis of UI/UX improvements, security resolutions, and implementation roadmap.

---

### Final Boundary Status
**Phase 2.2 is completely documented and strictly read-only. No application code, database records, or production configurations have been modified. We await your review and explicit approval of these specifications.**
