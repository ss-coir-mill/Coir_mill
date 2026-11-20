# Responsive Mobile & Desktop Layout Specification

**Author:** System Architecture & UI/UX Team  
**Date:** November 16, 2026  
**Status:** UI/UX Specification  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Responsive Strategy & Breakpoints

The Role & Permission interface is designed using Flutter's `LayoutBuilder` and adaptive widgets to deliver an optimal experience across desktop monitors, factory floor tablets, and supervisor mobile phones:

```
┌───────────────────────┬───────────────────────┬───────────────────────┐
│ Desktop View          │ Tablet View           │ Mobile View           │
│ Width >= 1200px       │ 768px <= Width < 1200 │ Width < 768px         │
├───────────────────────┼───────────────────────┼───────────────────────┤
│ Master-Detail Split   │ Adaptive Collapsible  │ Single-Column Stack   │
│ Side-by-side Layout   │ Master Pane           │ Full-Screen Flow      │
└───────────────────────┴───────────────────────┴───────────────────────┘
```

---

## 2. Desktop Layout (Width >= 1200px): Master-Detail Split View

On widescreen displays, administrators benefit from viewing the **Role Directory** (left) and the **Permission Editor** (right) simultaneously, eliminating back-and-forth navigation:

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│ Access Control > Roles & Permissions                                       [+ New Role]│
├───────────────────────────────┬────────────────────────────────────────────────────────┤
│ LEFT: ROLE DIRECTORY (360px)  │ RIGHT: PERMISSION WORKFLOW EDITOR (Flexible Width)     │
│ [ 🔍 Search roles...        ] │ [Chief Accountant] [Scope: Company] [1 User Assigned]  │
│ Filter: [All] [Org] [Company] │ "Manages Daily Ledger, cash books, and payroll disburse"│
│ ┌───────────────────────────┐ │ [Apply Preset ▼]  [Preview Access]  [Save Changes]     │
│ │ Super Administrator       │ ├────────────────────────────────────────────────────────┤
│ │ 88 perms • 1 user         │ │ [ 🔍 Search permissions in this role...              ] │
│ └───────────────────────────┘ │ ▼ HR & LABOUR MANAGEMENT (6 of 16 Allowed)             │
│ ┌───────────────────────────┐ │   ┌──────────────────────────────────────────────────┐ │
│ │ ▶ Chief Accountant (Active│ │   │ View Employee Directory              [ ALLOWED ] │ │
│ │ 32 perms • 1 user         │ │   │ 🟢 Operational • View worker list and rates.     │ │
│ └───────────────────────────┘ │   └──────────────────────────────────────────────────┘ │
│ ┌───────────────────────────┐ │   ┌──────────────────────────────────────────────────┐ │
│ │ Plant Supervisor          │ │   │ Disburse Salary Advance Funds        [ ALLOWED ] │ │
│ │ 14 perms • 2 users        │ │   │ 🔴 Financial • Releases cash loans to workers.   │ │
│ └───────────────────────────┘ │   └──────────────────────────────────────────────────┘ │
│ ┌───────────────────────────┐ │ ► PURCHASES & SUPPLIERS (3 of 8 Allowed)               │
│ │ Plant Worker              │ │ ► SALES, DISPATCH & BILLING (3 of 8 Allowed)           │
│ │ 2 perms • 0 users         │ │ ► INVENTORY & WAREHOUSE (2 of 7 Allowed)               │
│ └───────────────────────────┘ │ ▼ TREASURY & DAILY LEDGER (9 of 10 Allowed)            │
└───────────────────────────────┴────────────────────────────────────────────────────────┘
```

### Desktop Benefits:
- **Instant Role Switching**: Clicking any role in the left list updates the right pane in 0 milliseconds without re-fetching.
- **Unsaved Changes Lock**: If the right pane has unsaved edits, clicking another role in the left list displays a side-by-side confirmation prompt.

---

## 3. Tablet Layout (768px <= Width < 1200px): Adaptive Drawer

On tablets (such as iPads or Android tablets used in factory offices):
- The left Role Directory collapses into an **expandable slide-out navigation panel** (accessed via a menu hamburger icon).
- The full screen width is dedicated to the **Permission Workflow Editor**.
- Capability cards are rendered in a **2-column responsive grid**:

```
┌────────────────────────────────────────────────────────────────────────┐
│ [≡ Roles] Access Control > Chief Accountant                [Save (3)]  │
├────────────────────────────────────────────────────────────────────────┤
│ Chief Accountant (Company Scope) • 32 of 88 Allowed                    │
│ [ 🔍 Search permissions...                                           ] │
├────────────────────────────────────┬───────────────────────────────────┤
│ ┌────────────────────────────────┐ │ ┌───────────────────────────────┐ │
│ │ View Employee Directory        │ │ │ Disburse Salary Advance Funds │ │
│ │ [ ALLOWED ]                    │ │ │ [ ALLOWED ]                   │ │
│ │ 🟢 Operational                 │ │ │ 🔴 Financial                  │ │
│ └────────────────────────────────┘ │ └───────────────────────────────┘ │
│ ┌────────────────────────────────┐ │ ┌───────────────────────────────┐ │
│ │ Calculate Monthly Payroll      │ │ │ Disburse Monthly Salary       │ │
│ │ [ ALLOWED ]                    │ │ │ [ ALLOWED ]                   │ │
│ │ 🟡 Sensitive                   │ │ │ 🔴 Financial                  │ │
│ └────────────────────────────────┘ │ └───────────────────────────────┘ │
└────────────────────────────────────┴───────────────────────────────────┘
```

---

## 4. Mobile Layout (Width < 768px): Single-Column Stack

On mobile devices, multi-column tables are completely eliminated to prevent horizontal overflow and awkward 2D panning:

```
┌───────────────────────────────────────┐
│ Access Control > Roles          [ + ] │
├───────────────────────────────────────┤
│ [ 🔍 Search roles...                ] │
│ Scope: [All] [Org] [Company]          │
├───────────────────────────────────────┤
│ ┌───────────────────────────────────┐ │
│ │ Chief Accountant         [Active] │ │
│ │ 🏷️ Company Scope (Unit 1 Mill)    │ │
│ │ 📊 32 of 88 Permissions           │ │
│ │ 👤 1 Assigned User (siva)         │ │
│ │                                   │ │
│ │ [Configure Permissions >]         │ │
│ └───────────────────────────────────┘ │
│ ┌───────────────────────────────────┐ │
│ │ Plant Supervisor         [Active] │ │
│ │ 🏷️ Company Scope (Unit 1 Mill)    │ │
│ │ 📊 14 of 88 Permissions           │ │
│ │ 👤 2 Assigned Users               │ │
│ │                                   │ │
│ │ [Configure Permissions >]         │ │
│ └───────────────────────────────────┘ │
└───────────────────────────────────────┘
```

When the user taps **"Configure Permissions >"**, the application pushes the **Mobile Permission Editor Screen**:
- Sticky top header shows the Role Name and search field.
- Capability cards appear as single-column full-width tiles.
- The toggle switch is aligned to the right edge with a minimum **48x48dp touch target**.
- Sticky Save Bar floats at the bottom, positioned safely above the Android/iOS system navigation bar.

---

## 5. Touch Target & Accessibility Standards

1. **Touch Targets**: All switches, expand/collapse chevron buttons, and chips have a minimum tap target of **48 × 48 logical pixels** (`MaterialTapTargetSize.padded`).
2. **Typography Scaling**: Uses `TextScaler` ensuring that when a mill manager enables high-contrast large fonts on their mobile phone (120% scale), text wraps cleanly without clipping or pixel overflow errors (`overflow: TextOverflow.ellipsis`).
3. **No Horizontal Scrolling**: Eliminates all horizontal single-row scroll ribbons. The viewport scrolls purely along the vertical Y-axis.
