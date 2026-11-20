# Role Details & Permission Editor Specification

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** UI/UX Specification  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Screen Architecture: Header & Workflow Editor

When an administrator selects a role from the Overview screen, the interface smoothly transitions into the **Role Details & Workflow Permission Editor**.

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ Access Control > Roles > [Chief Accountant]                                            │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ ROLE HEADER:                                                                           │
│ Chief Accountant                         [Active Role] [Scope: Company - Pollachi Mill]│
│ "Manages liquidity, Daily Ledger, supplier payments, salary disbursement & vouchers."  │
│ 👥 Assigned to 1 User: [ 👤 siva (ID #132) ]              🕒 Last Updated: Today, 14:20 │
│ Actions: [Apply Preset Template ▼]  [Preview Access Summary]  [Duplicate]  [Rename]    │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ [ 🔍 Search permissions by keyword (e.g. salary, voucher, advance)...                ] │
│ Quick Filters: [Show All (88)]  [Allowed Only (32)]  [Financial (14)]  [Sensitive (12)] │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ ▼ HR & LABOUR MANAGEMENT (6 of 16 Allowed)                    [Group Options ▼]        │
│   Workflow: Employee Directory                                                         │
│   ┌──────────────────────────────────────────────────────────────────────────────┐     │
│   │ View Employee Directory                                         [ ALLOWED ]  │     │
│   │ 🟢 Operational • View worker list, wage types, and contact info.             │     │
│   │ Code: hr.employees.view                                                      │     │
│   └──────────────────────────────────────────────────────────────────────────────┘     │
│   Workflow: Salary Advance Loans                                                       │
│   ┌──────────────────────────────────────────────────────────────────────────────┐     │
│   │ Disburse Salary Advance Funds                                   [ ALLOWED ]  │     │
│   │ 🔴 Financial • Releases cash/bank loan funds to workers and debits accounts. │     │
│   │ Code: hr.advances.disburse                                                   │     │
│   └──────────────────────────────────────────────────────────────────────────────┘     │
│   ┌──────────────────────────────────────────────────────────────────────────────┐     │
│   │ Record Advance Request                                           [ DENIED ]  │     │
│   │ 🟢 Operational • Log worker loan application and repayment schedule.         │     │
│   │ Code: hr.advances.create                                                     │     │
│   └──────────────────────────────────────────────────────────────────────────────┘     │
│                                                                                        │
│ ► PURCHASES & RAW MATERIALS (3 of 8 Allowed)                  [Group Options ▼]        │
│ ► SALES, DISPATCH & BILLING (3 of 8 Allowed)                  [Group Options ▼]        │
│ ► INVENTORY & WAREHOUSE (2 of 7 Allowed)                      [Group Options ▼]        │
│ ► COIR PRODUCTION & PROCESSING (0 of 5 Allowed)               [Group Options ▼]        │
│ ► UNIVERSAL ASSET MANAGEMENT (2 of 13 Allowed)                [Group Options ▼]        │
│ ▼ TREASURY & DAILY LEDGER (9 of 10 Allowed)                   [Group Options ▼]        │
│ ► SETTINGS & MASTER CONFIGURATION (0 of 14 Allowed)           [Group Options ▼]        │
│ ► ANALYTICS & SYSTEM ADMINISTRATION (7 of 7 Allowed)          [Group Options ▼]        │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ STICKY BOTTOM BAR:                                                                     │
│ ⚠️ You have 3 unsaved changes to role 'Chief Accountant'        [Discard] [Save Changes]│
└────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Header Components & Metadata

### 2.1 Role Identity & Context
- **Role Title**: Displayed prominently with an edit icon for quick renaming.
- **Scope Chip**:
  - Displays actual tenancy scope (`System`, `Organisation`, or `Company`) and the specific company/organization boundary.
- **Assigned Users Pill**:
  - Displays user avatars. Clicking navigates directly to the User Assignment Center filtered for this role.
- **Preset Applicator (`Apply Preset Template ▼`)**:
  - Dropdown menu allowing administrators to reset or populate the role from standard blueprints (`Accountant Preset`, `Manager Preset`, etc.) with full diff confirmation.

---

## 3. The 9 Business Workflow Groups & Permission Presentation

### 3.1 Permission Card Anatomy
Each capability is presented as an independent, readable card:

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ Capability Display Title                                              [ Switch: ON/OFF ]│
│ [Badge: Financial 🔴] [Workflow: Payroll Disbursement]                                  │
│ Explanation: "Approve and release monthly salary bank transfers, debiting the company  │
│ payment account and generating Daily Ledger salary vouchers."                          │
│                                                                                        │
│ ℹ️ Technical Code: hr.payroll.disburse (Click to copy)                                 │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

### 3.2 Visual Risk Badges
1. 🟢 **Operational**: Standard day-to-day data entry (e.g., *Record Daily Attendance*, *Log Husk Inward*).
2. 🟡 **Sensitive / Admin**: Configuration, master records, and schemas (e.g., *Configure Dynamic Category Schemas*, *Manage Item Master*).
3. 🔴 **Financial**: Monetary disbursement, collections, and bank balance movements (e.g., *Disburse Salary*, *Pay Vendor*, *Collect Receipt*).
4. 🟣 **Destructive / Reversal**: Permanent deletions or financial cancellations (e.g., *Reverse Financial Voucher*, *Cancel Sales Invoice*, *Decommission Asset*).

---

## 4. Unsaved Changes Guard & Save Confirmation

### 4.1 Sticky Save Bar
- Appears at the bottom of the viewport whenever `_dirtyPermissions.isNotEmpty`.
- Clearly displays the exact count of modified permissions:
  > *"You have 4 unsaved changes: +2 granted, -2 revoked"*
- Actions:
  - `Discard Changes`: Prompts confirmation to revert all toggles to the last saved state.
  - `Save Changes`: Opens the **Impact Summary Modal**.

### 4.2 Impact Summary Modal (Save Confirmation)
Before committing changes to the database, a diff modal presents the consequences:

```
┌────────────────────────────────────────────────────────────────────────┐
│ Confirm Permission Changes: Chief Accountant                     [X]   │
├────────────────────────────────────────────────────────────────────────┤
│ You are about to update access for role 'Chief Accountant'.            │
│ This will immediately affect 1 active user (siva).                     │
│                                                                        │
│ 🟢 PERMISSIONS TO BE GRANTED (+2):                                     │
│  • hr.advances.view (View Salary Advances)                             │
│  • ledger.reports.export (Export Ledger & Cash Books)                  │
│                                                                        │
│ 🔴 PERMISSIONS TO BE REVOKED (-1):                                     │
│  • purchases.orders.edit (Edit Purchase Order)                         │
│                                                                        │
│ ⚠️ SENSITIVE CAPABILITY NOTICE:                                         │
│ No destructive or system-admin permissions are being granted.          │
├────────────────────────────────────────────────────────────────────────┤
│ [Back to Editing]                                [Confirm & Save Now]  │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 5. "Preview Final Role Access" Modal

Administrators can click **"Preview Access Summary"** at any time to see the consolidated access profile:
- **Total Allowed**: `32 / 88 Permissions`
- **Financial Reach**: Can disburse payroll, advances, vendor payments, and maintenance bills up to authorized account limits.
- **Operational Reach**: Full read transparency across procurement, warehouse inventory, and sales.
- **Admin Restrictions**: Zero access to modify employee records, alter bank opening balances, or change system settings.
