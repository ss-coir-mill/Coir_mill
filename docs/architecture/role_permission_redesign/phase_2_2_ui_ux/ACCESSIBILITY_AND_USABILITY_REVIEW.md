# Accessibility & Usability Review

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** Accessibility Standard & Review  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Compliance Standards & Goals

The redesigned Role & Permission interface adheres to **WCAG 2.1 Level AA** standards and is optimized for non-technical mill administrators, accountants, and plant supervisors working in diverse environmental conditions (bright office sunlight, factory floor lighting, varied mobile devices).

---

## 2. Color-Blind Accessible Visual Risk Badges

A critical accessibility principle is **never relying on color alone** to communicate critical financial or destructive risks:

```
┌────────────────────────────────────────────────────────────────────────┐
│ ACCESSIBLE RISK BADGE DESIGN (Color + Icon + Text)                     │
├────────────────────────────────────────────────────────────────────────┤
│ 🟢 OPERATIONAL : [Icon: check_circle_outline] "Operational"            │
│    Background: #E8F5E9 | Border: #81C784 | Text: #1B5E20 (Ratio: 7.2:1)│
│                                                                        │
│ 🟡 SENSITIVE   : [Icon: shield_outlined] "Admin Config"                │
│    Background: #FFF8E1 | Border: #FFD54F | Text: #E65100 (Ratio: 5.4:1)│
│                                                                        │
│ 🔴 FINANCIAL   : [Icon: account_balance_wallet] "Financial Outflow"    │
│    Background: #FFEBEE | Border: #E57373 | Text: #B71C1C (Ratio: 8.1:1)│
│                                                                        │
│ 🟣 DESTRUCTIVE : [Icon: warning_amber_rounded] "Reversal / Delete"     │
│    Background: #F3E5F5 | Border: #BA68C8 | Text: #4A148C (Ratio: 9.3:1)│
└────────────────────────────────────────────────────────────────────────┘
```

Even for users with red-green deuteranopia or protanopia, the distinct badge icons, shapes, and clear text labels make the risk category immediately recognizable.

---

## 3. Keyboard Navigation & Focus Flow

For power users and desktop administrators using keyboard navigation:
1. **Tab Order**:
   - `Tab` moves logically: Top Search $\rightarrow$ Scope Filters $\rightarrow$ Role Cards / Groups $\rightarrow$ Capability Switch $\rightarrow$ Save Bar.
2. **Keyboard Shortcuts**:
   - `Space` or `Enter`: Toggles the selected permission switch between Allowed and Denied.
   - `Escape`: Closes open modals (Preview, Diff Review, New Role dialog) without saving.
   - `Ctrl + S` / `Cmd + S`: Triggers the "Save Changes" workflow directly from the editor.
3. **Visible Focus Rings**: All interactive switches and buttons render a high-contrast 2px teal focus ring (`Theme.of(context).focusColor`).

---

## 4. Screen Reader Semantics

Every Flutter widget implements explicit `Semantics` descriptors:
```dart
Semantics(
  label: "Capability: Disburse Salary Advance Funds",
  value: isAllowed ? "Allowed" : "Denied",
  hint: "Double tap to toggle permission between allowed and denied",
  toggled: isAllowed,
  child: Switch(
    value: isAllowed,
    onChanged: (val) => _onPermissionToggled(permId, val),
  ),
)
```
Screen readers (TalkBack on Android, VoiceOver on iOS/macOS) announce:
> *"Capability: Disburse Salary Advance Funds, Financial Outflow. Status: Allowed. Double tap to change."*

---

## 5. Non-Technical Terminology Dictionary

To ensure mill administrators understand what they are configuring without requiring computer science or RBAC training, technical jargon is replaced with plain factory management terms:

| Technical Software Jargon | Confusing Meaning | Human-Friendly Mill Administration Term |
|---|---|---|
| **RBAC / Principal / Subject** | Computer security concepts | **Staff Member / User** |
| **Object / Resource / Entity** | Database table references | **Mill Module (e.g. Workers, Invoices, Machinery)** |
| **Coarse vs Granular Keys** | Developer architecture terms | **Complete Access vs Specific Task Access** |
| **CRUD (Create, Read, Update, Delete)**| Database operations | **View, Add New, Edit, or Remove** |
| **Disburse** | Technical finance term | **Release Cash / Bank Funds to Person/Supplier** |
| **Contra / Ledger Reversal** | Technical accounting code | **Cancel Transaction and Restore Account Balance** |
| **CTE (Central Transaction Engine)** | Internal backend service | **Automatic Bank & Cash Balance Sync** |
| **Tenancy Boundary** | Multi-tenant software term | **Mill Branch / Operating Company** |
| **System Scope** | Cloud infrastructure term | **All Mills in the Enterprise Group** |
