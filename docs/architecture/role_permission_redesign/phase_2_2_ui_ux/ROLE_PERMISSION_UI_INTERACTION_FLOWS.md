# Role & Permission UI Interaction Flows

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** UI/UX Interaction Specification  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Flow 1: Browsing Roles & Selecting Active Role

```mermaid
sequenceDiagram
    participant Admin as Mill Administrator
    participant UI as Role Overview UI
    participant Store as Local State / Cache
    participant API as FastAPI Backend

    Admin->>UI: Open Settings -> Access Control
    UI->>API: GET /roles/ and GET /user-roles/
    API-->>UI: Roles List + Live User Counts
    UI->>Admin: Display Role Cards with Scope & User Badges
    Admin->>UI: Types "Accountant" in Search Bar
    UI->>Store: Filter roles by name/description
    UI->>Admin: Highlight "Chief Accountant" card
    Admin->>UI: Click "Configure Access"
    UI->>Store: Set _selectedRoleId = 100007
    UI->>Admin: Transition to Workflow Permission Editor (Part B)
```

---

## 2. Flow 2: Permission Editing, Dirty State & Save Confirmation

```mermaid
sequenceDiagram
    participant Admin as Mill Administrator
    participant Editor as Workflow Permission Editor
    participant Guard as Unsaved Changes Guard
    participant API as FastAPI Backend

    Admin->>Editor: Toggles 'hr.payroll.disburse' from DENIED to ALLOWED
    Editor->>Editor: Update _dirtyPermissions set (+1 change)
    Editor->>Admin: Render Sticky Bottom Save Bar: "1 unsaved change"
    
    alt Admin attempts to navigate away or switch role
        Admin->>Editor: Clicks different role card
        Editor->>Guard: Intercept navigation (dirty state detected)
        Guard->>Admin: Modal: "You have unsaved changes to 'Chief Accountant'. Discard or Save?"
        alt Discard
            Admin->>Guard: Click "Discard"
            Guard->>Editor: Revert local state to initial permissions
            Editor->>Admin: Switch to new role
        else Save
            Admin->>Guard: Click "Review & Save"
        end
    end

    Admin->>Editor: Clicks "Save Changes" on Sticky Bar
    Editor->>Admin: Open Impact Summary Modal (Shows Diff: +1 Granted, -0 Revoked)
    Admin->>Editor: Click "Confirm & Save Now"
    Editor->>API: POST /roles/100007/permissions with new permission set
    API-->>Editor: 200 OK + Updated Role Permissions
    Editor->>Editor: Clear _dirtyPermissions, hide sticky bar
    Editor->>Admin: Toast notification: "Permissions saved successfully"
```

---

## 3. Flow 3: Applying Role Preset Templates with Diff Review

```mermaid
sequenceDiagram
    participant Admin as Mill Administrator
    participant Editor as Permission Editor
    participant Diff as Preset Diff Modal
    participant API as FastAPI Backend

    Admin->>Editor: Clicks "Apply Preset Template ▼"
    Editor->>Admin: Shows Dropdown: "Accountant Preset (32)", "Manager Preset (38)", etc.
    Admin->>Editor: Selects "Accountant Preset"
    Editor->>Diff: Calculate Difference between Current Matrix and Preset
    Diff->>Admin: Display Comparison Dialog:
    Note over Diff,Admin: Gained: +6 permissions (e.g. ledger.reconciliation.perform)<br/>Lost: -2 permissions (e.g. purchases.orders.edit)<br/>Unchanged: 26 permissions
    Admin->>Diff: Click "Apply Preset Changes"
    Diff->>Editor: Update local state to match preset (marks as Dirty)
    Editor->>Admin: Highlight updated cards; Sticky Save Bar appears
    Admin->>Editor: Clicks "Save Changes" to commit to DB
```

---

## 4. Flow 4: Creating a Custom Role

```mermaid
sequenceDiagram
    participant Admin as Mill Administrator
    participant Modal as Create Role Modal
    participant API as FastAPI Backend

    Admin->>Modal: Clicks "+ New Role"
    Modal->>Admin: Prompt Name, Description, Scope, and Base Template
    Admin->>Modal: Enters "Assistant Plant Manager", Company Scope, Template: "Manager Preset"
    Modal->>API: POST /roles/ with payload (name, scope, description)
    API-->>Modal: 201 Created (New Role ID #100015)
    Modal->>API: POST /roles/100015/permissions (Cloning 38 template permissions)
    API-->>Modal: 200 OK
    Modal->>Admin: Close modal, automatically open Editor for ID #100015
```

---

## 5. Flow 5: Assigning Role to a User with Authority Verification

```mermaid
sequenceDiagram
    participant Admin as Mill Administrator
    participant UI as User Assignment UI
    participant Guard as Authority & Scope Guard
    participant API as FastAPI Backend

    Admin->>UI: Selects User 'siva' -> Clicks "Change Role"
    UI->>Admin: Opens Role Assignment Modal
    Admin->>UI: Selects Role 'Chief Accountant' in 'Unit 1 Pollachi'
    UI->>Guard: Verify (CurrentAdmin.scope >= Role.scope) AND (CurrentAdmin.mill == Target.mill)
    alt Authority Check Fails (e.g. Company admin trying to assign SuperAdmin)
        Guard->>Admin: Error: "You do not have authority to assign System-level roles."
        UI->>UI: Disable Confirm Button
    else Authority Check Passes
        Guard->>UI: Authority Verified
        Admin->>UI: Clicks "Review Access Changes"
        UI->>Admin: Pre-Commit Access Diff: (+22 Gained, -4 Lost)
        Admin->>UI: Click "Confirm Assignment"
        UI->>API: POST /user-roles/ with (user_id, role_id, company_id)
        API-->>UI: 200 OK (UserRole updated, audit_log inserted)
        UI->>Admin: Success toast: "Role 'Chief Accountant' assigned to siva"
    end
```
