# Role Overview Screen Specification

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** UI/UX Specification  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Screen Purpose & Layout Architecture

The **Role Overview** serves as the primary landing interface for access control management. It presents all existing roles as clean, informative **Role Cards** with live metrics derived from actual database records.

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ Access Control > Roles & Permissions                                                   │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ [Search roles by name or responsibility...       ] [Filter: All Scopes ▼] [+ New Role] │
│ Filter Chips: [All (9)] [System (1)] [Organisation (3)] [Company (5)] [Read-Only (1)]   │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ ROLE DIRECTORY:                                                                        │
│ ┌────────────────────────────────────┐  ┌────────────────────────────────────┐         │
│ │ Super Administrator         ACTIVE │  │ Chief Executive Officer     ACTIVE │         │
│ │ Scope: SYSTEM WIDE                 │  │ Scope: ORGANISATION (Group-Wide)   │         │
│ │ 88 of 88 Permissions Granted      │  │ 42 of 88 Permissions Granted      │         │
│ │ 👤 1 Assigned User                 │  │ 👤 1 Assigned User                 │         │
│ │ Global platform administration and │  │ Executive multi-mill monitoring,   │         │
│ │ system database management.        │  │ financial approvals, and auditing. │         │
│ │                   [Edit Access >]  │  │                   [Edit Access >]  │         │
│ └────────────────────────────────────┘  └────────────────────────────────────┘         │
│ ┌────────────────────────────────────┐  ┌────────────────────────────────────┐         │
│ │ Mill Administrator          ACTIVE │  │ Chief Accountant            ACTIVE │         │
│ │ Scope: COMPANY (Unit 1 Mill)       │  │ Scope: COMPANY (Unit 1 Mill)       │         │
│ │ 73 of 88 Permissions Granted      │  │ 32 of 88 Permissions Granted      │         │
│ │ 👤 2 Assigned Users                │  │ 👤 1 Assigned User                 │         │
│ │ Complete operational authority     │  │ Cash and bank books, Daily Ledger, │         │
│ │ over a single coir manufacturing   │  │ payroll disburse, and vouchers.    │         │
│ │                   [Edit Access >]  │  │                   [Edit Access >]  │         │
│ └────────────────────────────────────┘  └────────────────────────────────────┘         │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Component Breakdown & Data Binding

### 2.1 Search & Filter Toolbar
- **Live Search Bar**: Real-time text filter matching `Role.name` or `Role.description`.
- **Scope Filter Segmented Control**:
  - `All`: Shows all active roles.
  - `System Level`: Filters roles with `scope == 'system'`.
  - `Organisation Level`: Filters roles with `scope == 'organisation'`.
  - `Company Level`: Filters roles with `scope == 'company'`.
- **Access Profile Filter**:
  - `All Profiles` | `Standard Operational` | `Read-Only / Auditor`
- **"+ New Role" Action Button**: Opens the role creation dialog.

---

### 2.2 Role Card Anatomy

Each card communicates a role's essential characteristics at a glance:

```
┌────────────────────────────────────────────────────────┐
│ [Icon] Role Display Name                   [Active]     │
│ 🏷️ Scope Badge (System / Org / Company)                │
│                                                        │
│ 📊 Permissions: [██████████░░░░░] 42 of 88 granted    │
│ 👥 Assigned Users: 1 user (Click to view avatars)     │
│                                                        │
│ 📝 Description: "Executive multi-mill monitoring,      │
│    financial approvals, and compliance reporting."     │
│                                                        │
│ ------------------------------------------------------ │
│ [Duplicate] [Delete]                 [Configure Access]│
└────────────────────────────────────────────────────────┘
```

#### Card Elements & Database Source:
1. **Title & Status**:
   - `Role.name` (e.g., "Chief Accountant") with green `Active` or grey `Inactive` status chip.
2. **Scope Chip**:
   - **System Level**: Purple badge (`Icons.public`)
   - **Organisation Level**: Indigo badge (`Icons.corporate_fare`)
   - **Company Level**: Teal badge (`Icons.factory`)
3. **Permission Coverage Bar**:
   - Progress bar showing `granted_count / 88`.
   - Tooltip details: `14 Financial, 8 Sensitive, 20 Operational`.
4. **Assigned Users Count**:
   - Live count derived from `SELECT count(*) FROM user_roles WHERE role_id = :id AND is_active = true`.
   - Clicking opens a popover displaying usernames and avatar chips.
5. **Business Responsibility Description**:
   - Plain-English description explaining what kind of staff member should hold this role.
6. **Action Buttons**:
   - `Configure Access`: Selects this role and opens the Permission Editor (Part B).
   - `Duplicate`: Creates a new role cloning this role's permissions as a starting draft.
   - `Delete`: Prompts confirmation to delete (blocked if users are assigned or if `is_system_role == true`).

---

## 3. "Create New Role" Modal Specification

When an administrator clicks **"+ New Role"**, a guided creation modal appears:

```
┌────────────────────────────────────────────────────────────────────────┐
│ Create New Role                                                  [X]   │
├────────────────────────────────────────────────────────────────────────┤
│ Role Name *                                                            │
│ [ e.g. Assistant Mill Manager                                        ] │
│                                                                        │
│ Business Responsibility / Description                                  │
│ [ Describe what tasks this role handles in the mill...              ] │
│                                                                        │
│ Authority Scope *                                                      │
│ ( ) Company Level       - Operates within one mill branch (Recommended)│
│ ( ) Organisation Level  - Operates across all mills in the enterprise  │
│ ( ) System Level        - Unrestricted global platform access (Admin)  │
│                                                                        │
│ Starting Permission Template (Optional)                                │
│ [ Start from: Manager Preset (38 permissions)                        ▼]│
│ 💡 Copies the standard Manager permissions as an initial starting      │
│    draft. You can customize every capability in the next step.         │
│                                                                        │
├────────────────────────────────────────────────────────────────────────┤
│ [Cancel]                                       [Create & Edit Access]  │
└────────────────────────────────────────────────────────────────────────┘
```

### Validation & Security Rules:
1. **Scope Authority Check**:
   - An administrator with Company-level authority **cannot** select Organisation or System scope (options are disabled with a lock icon).
   - An Organization Admin can select Company or Organisation scope, but **cannot** select System scope.
2. **Name Uniqueness**: Role names must be unique within the selected organization/company boundary.
3. **Next Step**: Clicking `Create & Edit Access` commits the role record and immediately opens the Permission Editor for that role.
