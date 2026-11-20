# Phase 2: Frontend UI/UX Redesign Specification

This specification defines the modern, intuitive, and responsive redesign of the Role Permissions screen (`frontend/lib/screens/settings/role_permission_screen.dart`).

---

## 1. UI Architecture & Structural Redesign

The legacy 3,279-line file with manual horizontal scrolling tabs and 70 lines of string-remapping hacks will be replaced with a clean, modular component architecture:

```mermaid
graph TD
    A[RolePermissionScreen] --> B[Top Role Selector Ribbon + 'Add Role' Button]
    A --> C[Action Toolbar: Real-time Search + 'Apply Preset' + 'Save Changes']
    A --> D[Vertical Module Accordion List - 9 Core Modules]
    
    D --> M1[Module 1: HR & Payroll]
    D --> M2[Module 2: Purchases & Vendors]
    D --> M3[Module 3: Sales & Customers]
    D --> M4[Module 4: Inventory & Warehouse]
    D --> M5[Module 5: Production & Processing]
    D --> M6[Module 6: Universal Assets]
    D --> M7[Module 7: Treasury & Daily Ledger]
    D --> M8[Module 8: Settings & Master Config]
    D --> M9[Module 9: Analytics & Administration]
    
    M1 --> GRID[Clean 4-Column + Special Action Matrix]
    A --> E[Sticky Footer Bar: Unsaved Changes Indicator + Cancel / Save]
```

---

## 2. Key UI/UX Innovations

### 2.1 Vertical Module Accordion (Replacing Horizontal Tab Ribbons)
- Eliminates the left/right arrow scroll buttons.
- Each module has an expandable card showing:
  - Module icon & title (e.g., `HR & Payroll`).
  - Active permissions count badge (e.g., `8 of 11 granted`).
  - **Module-Level "Grant All / Revoke All" Master Switch**: One-click configuration for an entire module.

### 2.2 Standard 4-Column Action Matrix
Within each expanded module accordion, permissions are displayed in clean, structured cards grouped by sub-feature:

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ Feature: Employee Directory                                                            │
│ ┌─────────────────┬─────────────────┬─────────────────┬──────────────────────────────┐ │
│ │ [x] View        │ [x] Create      │ [x] Edit        │ [ ] Delete                   │ │
│ │ View list & info│ Add new worker  │ Update details  │ Remove worker profile        │ │
│ └─────────────────┴─────────────────┴─────────────────┴──────────────────────────────┘ │
│                                                                                        │
│ Feature: Payroll Processing                                                            │
│ ┌─────────────────┬─────────────────────────────┬────────────────────────────────────┐ │
│ │ [x] View        │ [x] Calculate               │ [x] Disburse (Financial)           │ │
│ │ Monthly slips   │ Run salary algorithm        │ Debit bank & create vouchers       │ │
│ └─────────────────┴─────────────────────────────┴────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

### 2.3 Instant Real-Time Search & Highlight
- A persistent search bar at the top of the screen:
  - Typing "salary" or "advance" automatically expands the `HR & Payroll` accordion and highlights matching permission cards.
  - Typing "voucher" or "reconcile" expands the `Daily Ledger` accordion.

### 2.4 "Apply Default Preset" Template Button
- A dropdown button on the top toolbar:
  - *"Apply Preset $\rightarrow$ Accountant"* $\rightarrow$ Checks all 28 recommended accountant permissions in one click.
  - *"Apply Preset $\rightarrow$ Manager"* $\rightarrow$ Checks all 35 operations permissions.
  - *"Apply Preset $\rightarrow$ Supervisor"* $\rightarrow$ Checks all 12 floor supervisor permissions.
  - *"Apply Preset $\rightarrow$ Auditor (Read Only)"* $\rightarrow$ Checks all 21 view permissions.
- Prevents mill administrators from having to configure roles from scratch.

### 2.5 Unsaved Changes Guard
- If a user modifies permission checkboxes and attempts to click a different role or navigate away, an alert dialog appears:
  > *"You have unsaved changes to role 'Accountant'. Do you want to save your changes or discard them?"*

---

## 3. Component Code Architecture

Instead of a monolithic 3,279-line file, the screen will be organized cleanly:
1. `role_permission_screen.dart`: Main container, role selection ribbon, search controller, dirty state management.
2. `widgets/role_permission/module_accordion.dart`: Expandable module section with master grant/revoke switch.
3. `widgets/role_permission/permission_card.dart`: Human-readable toggle card with title, action badge, and description.
4. `widgets/role_permission/preset_dialog.dart`: Role template applicator dialog.
5. `widgets/role_permission/unsaved_changes_dialog.dart`: Navigation guard.
