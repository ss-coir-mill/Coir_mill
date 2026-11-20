# User-Role Assignment Screen Specification

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** UI/UX Specification  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Purpose & Core Security Objectives

The **User-Role Assignment Screen** provides a dedicated, transparent interface for granting role memberships to staff members. It replaces the complex 1,637-line legacy screen (`user_role_assignment_screen.dart`) with an intuitive, authority-guarded workflow.

### Core Security Invariants:
1. **No Self-Elevation**: An administrator cannot edit their own role assignment.
2. **No Upward Delegation**: An administrator cannot assign a role holding a higher authority level or permissions they do not possess.
3. **Tenant Boundary Enforcement**:
   - Company Admins can assign roles strictly within their active mill branch.
   - Organization Admins can assign roles strictly within child companies of their organization.
   - Cross-organization role assignment is strictly prohibited and blocked at both UI and API levels.

---

## 2. Screen Layout & User Directory View

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ Access Control > User Role Assignments                                                 │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ [Search user by name or username...              ] [Company: Pollachi Mill ▼] [+ Assign]│
│ Filter: [All Users (9)] [Assigned (7)] [Unassigned (2)] [Organization Users (3)]        │
├────────────────────────────────────────────────────────────────────────────────────────┤
│ USER ASSIGNMENT DIRECTORY:                                                             │
│ ┌────────────────────────────────────────────────────────────────────────────────────┐ │
│ │ 👤 siva (Username: siva • ID #132)                                    [ACTIVE USER]│ │
│ │ Operating Company: SS Coir Mill - Unit 1 Pollachi                                   │ │
│ │ Current Role: 🏷️ Chief Accountant (Company Scope • 32 Permissions)                  │ │
│ │ Assigned By: admin (2026-11-10)               [View Access] [Change Role] [Revoke] │ │
│ └────────────────────────────────────────────────────────────────────────────────────┘ │
│ ┌────────────────────────────────────────────────────────────────────────────────────┐ │
│ │ 👤 kuppusammy (Username: kuppusammy • ID #131)                        [ACTIVE USER]│ │
│ │ Operating Company: SS Coir Mill - Unit 1 Pollachi                                   │ │
│ │ Current Role: 🏷️ Plant Supervisor (Company Scope • 14 Permissions)                 │ │
│ │ Assigned By: admin (2026-11-04)               [View Access] [Change Role] [Revoke] │ │
│ └────────────────────────────────────────────────────────────────────────────────────┘ │
│ ┌────────────────────────────────────────────────────────────────────────────────────┐ │
│ │ 👤 vijay (Username: vijay • ID #100008)                               [ACTIVE USER]│ │
│ │ Operating Scope: Enterprise-Wide (All Companies in SS Coir Group)                    │ │
│ │ Current Role: 🏷️ Chief Executive Officer (Organisation Scope • 42 Permissions)       │ │
│ │ Assigned By: superadmin (2026-11-01)          [View Access] [Change Role] [Revoke] │ │
│ └────────────────────────────────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 3. "Assign / Change Role" Modal Specification

When an administrator clicks **"Change Role"** or **"+ Assign Role"**, the following interactive dialog guides the assignment:

```
┌────────────────────────────────────────────────────────────────────────┐
│ Assign Role to User                                              [X]   │
├────────────────────────────────────────────────────────────────────────┤
│ Selected User:                                                         │
│ 👤 siva (ID #132 • siva@sscoir.com)                                    │
│ Active Mill: SS Coir Mill - Unit 1 Pollachi                            │
│                                                                        │
│ 1. Select Role to Assign *                                             │
│ [ Chief Accountant (Company Scope • 32 Permissions)                 ▼] │
│                                                                        │
│ Role Preview:                                                          │
│ 🏷️ Scope: Company Level (Restricted strictly to Unit 1 Pollachi)        │
│ 📊 Grants: 32 of 88 permissions                                        │
│ 🔴 Financial Authority: Payroll disburse, vendor payments, vouchers   │
│ 🟢 Operational Authority: Full ledger & stock transparency             │
│                                                                        │
│ 2. Authority Verification                                              │
│ ✅ Verified: You have authority to assign Company-level roles in       │
│    Unit 1 Pollachi.                                                    │
│                                                                        │
├────────────────────────────────────────────────────────────────────────┤
│ [Cancel]                                       [Review & Confirm Diff] │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 4. Pre-Commit Access Diff & Impact Dialog

Before saving an assignment, the system displays a clear **Permission Difference Preview**:

```
┌────────────────────────────────────────────────────────────────────────┐
│ Review Access Changes for 'siva'                                 [X]   │
├────────────────────────────────────────────────────────────────────────┤
│ Changing role from 'Plant Supervisor' to 'Chief Accountant'            │
│ Company: SS Coir Mill - Unit 1 Pollachi                                │
│                                                                        │
│ 🟢 PERMISSIONS GAINED (+22):                                           │
│  • hr.payroll.disburse (Disburse Salary Payments)                      │
│  • hr.advances.disburse (Disburse Salary Advance Funds)                │
│  • purchases.payments.disburse (Disburse Vendor Payments)              │
│  • ledger.daily.view (View Daily Ledger & Cash Book)                   │
│  • ledger.vouchers.create (Post Financial Vouchers)                    │
│  • ledger.reconciliation.perform (Reconcile Daily Books)               │
│                                                                        │
│ 🔴 PERMISSIONS LOST (-4):                                              │
│  • hr.attendance.mark (Mark Daily Attendance)                          │
│  • hr.job_work.create (Record Job Work Entry)                          │
│  • production.logs.create (Record Daily Production Batch)              │
│  • assets.maintenance.create (Log Maintenance Tickets)                 │
│                                                                        │
│ ⚠️ AUDIT LOG NOTICE:                                                   │
│ This role assignment change will be permanently logged in the system   │
│ audit trail with your admin username, timestamp, and IP address.       │
├────────────────────────────────────────────────────────────────────────┤
│ [Go Back]                                        [Confirm Assignment]  │
└────────────────────────────────────────────────────────────────────────┘
```

### Security Safeguards Implemented:
1. **Self-Elevation Lock**: If `current_user.id == target_user.id`, the "Change Role" button is disabled with tooltip: *"You cannot modify your own role assignment. Contact an organization administrator."*
2. **Upward Assignment Lock**: If a Mill Admin attempts to select `CEO`, `OrgAdmin`, or `SuperAdmin`, the option is disabled with a lock icon.
3. **Audit Trail**: Every assignment change writes to `audit_logs` capturing `previous_role`, `new_role`, `assigned_by`, and `timestamp`.
