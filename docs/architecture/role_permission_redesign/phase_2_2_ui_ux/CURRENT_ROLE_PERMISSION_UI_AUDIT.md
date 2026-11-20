# Current Role & Permission UI/UX Audit

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** Read-Only Audit & Usability Review  
**Target Repository:** `c:\ssms\Coir_mill-main`  
**Inspected Files:**
- `frontend/lib/screens/admin/role_management_screen.dart` (958 lines)
- `frontend/lib/screens/admin/role_permission_screen.dart` (3,445 lines)
- `frontend/lib/screens/admin/user_role_assignment_screen.dart` (1,637 lines)

---

## 1. Executive Summary of Current UI Architecture

The existing administration interface for Roles, Permissions, and User Assignments is fragmented across **three separate, disconnected screens** under `frontend/lib/screens/admin/`:

```mermaid
graph LR
    subgraph Current_Fragmented_UI [Current Disconnected Screens]
        S1[role_management_screen.dart<br/>(958 lines)<br/>Creates roles, lists names, simple cards]
        S2[role_permission_screen.dart<br/>(3,445 lines)<br/>Massive matrix with horizontal scroll arrows]
        S3[user_role_assignment_screen.dart<br/>(1,637 lines)<br/>Assigns roles to users across companies]
    end

    S1 -.->|No direct inline editing| S2
    S2 -.->|No direct user assignment view| S3
    S3 -.->|No permission preview| S2
```

Administrators must constantly jump between three separate menu destinations to perform routine tasks:
1. Create a role in `RoleManagementScreen`.
2. Navigate away to `RolePermissionScreen` to configure its checkboxes.
3. Navigate away again to `UserRoleAssignmentScreen` to assign that role to a staff member.

---

## 2. In-Depth Usability & Functional Audit

### 2.1 Audit of `role_permission_screen.dart` (3,445 lines)

#### Flaw 1: Horizontal Arrow Scrolling Bottleneck
- **Observed Code**: Lines 88-146 implement `_navScrollController`, `_scrollNav(bool forward)`, `_roleScrollController`, and `_scrollRoles(bool forward)`.
- **User Impact**: Roles and module tabs are locked inside horizontal single-row scroll views with small left/right arrow buttons. Administrators on laptops or tablets must click the right arrow 8 to 12 times just to scroll past early categories to reach `Ledger` or `Universal Assets`.

#### Flaw 2: The 70-Line String-Remapping Hack (Lines 1361-1430)
- **Observed Code**: The frontend actively disassembles database records at runtime to filter out legacy modules and remap dropdown lookups:
  ```dart
  if (perm.module == 'lookup') {
    if (perm.scope.contains('department')) targetCategory = 'HR';
    ...
  }
  if (category == 'sync' || category == 'lookups' || category == 'universal_assets') {
    continue; // Silently skip
  }
  ```
- **User Impact**: The UI flickers as it categorizes raw database strings into synthetic tabs. If a new permission code does not match the hardcoded string parser, it is either miscategorized or silently dropped from view.

#### Flaw 3: Cognitive Overload & Cryptic Technical Codes
- The matrix displays raw permission codes like `lookup.maintenance_particular_spare.create` or `assets.config.configure`.
- Non-technical mill managers have no way of knowing what real-world capability these checkboxes grant.

#### Flaw 4: Missing Permission Search & Discovery
- While there is a role search bar, there is **no keyword search for permissions**.
- An administrator trying to find "where to grant attendance marking" must manually click through 12 horizontal tabs and scan hundreds of checkboxes.

#### Flaw 5: State Fragility & Silent Data Loss
- Lines 520-560: If an administrator checks 15 permissions for `Accountant` and accidentally clicks the `Manager` role card before clicking "Save Changes", the uncommitted permission state is either wiped out or cross-pollinates into the next role without any unsaved changes warning dialog.

---

### 2.2 Audit of `role_management_screen.dart` (958 lines)

#### Flaw 1: Disconnected from Permissions
- The role cards in this screen show basic metadata (Role Name, Scope, Active Status, Description), but provide **zero visibility into what permissions the role holds**.
- To see what a role does, the admin must exit this screen and open `RolePermissionScreen`.

#### Flaw 2: Conflation of Scope and Tenant Hierarchy
- In `_showCreateRoleDialog()` (lines 66-72), scope selection relies on fragile role string checks (`cp.isSuperAdmin`) and forces selection of an Organization dropdown even when creating simple company-level roles.

---

### 2.3 Audit of `user_role_assignment_screen.dart` (1,637 lines)

#### Flaw 1: Opaque Assignment Consequences
- When assigning a role (e.g., `Supervisor`) to an employee, the interface shows only a dropdown with the role name.
- It provides **no summary of what permissions or access levels the user will actually receive**.

#### Flaw 2: Fragile Multi-Company Derivation (Lines 66-100)
- The code uses a 35-line fallback chain (`_orgIdForUser`) attempting to guess an employee's organization ID from user fields, company fields, and past assignments.
- If data is incomplete, assignments can be created with mismatched `organization_id` and `company_id`.

---

## 3. Comparative Summary: Current UI vs. Required Standard

| Usability Dimension | Current System (`frontend/lib/screens/admin/`) | Required Redesign Standard |
|---|---|---|
| **Navigation Structure** | 3 separate, unlinked screens (`role_mgmt`, `role_perm`, `user_role_assign`). | Unified, cohesive 3-pane Role & Permission Center. |
| **Role Navigation** | Single-row horizontal scroll ribbon with manual arrow buttons. | Clean role directory list/grid with search, scope filters, and user badges. |
| **Permission Layout** | Generic 4-column CRUD matrix with 380 cryptic technical keys. | Business workflow cards organized by operational capabilities (88 atomic keys). |
| **Independent Actions** | Forced into CRUD or hidden in dropdown lookups. | Prominently displayed independent capabilities (Disburse, Reconcile, Reverse). |
| **Search Capabilities** | Only role name search; zero permission search. | Real-time live search across permission names, business workflows, and descriptions. |
| **Sensitive Actions** | Checkboxes look identical for viewing reports vs. disbursing ₹1,00,000 cash. | Clear visual risk badges (Operational 🟢, Sensitive 🟡, Financial 🔴, Destructive 🟣). |
| **Unsaved Changes** | Silently wiped out when clicking another role card. | Prominent unsaved indicator with navigation guard modal preventing data loss. |
| **Role Presets** | Hidden or non-existent in UI. | One-click preset template applicator with diff preview before applying. |
| **Mobile / Responsive** | Horizontal matrix overflows, clips text, and requires 2D panning. | Fully responsive vertical card stack with adaptive master-detail views. |
