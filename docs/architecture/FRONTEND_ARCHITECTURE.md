# Frontend Architecture – SS Coir Account Manager

> **Audit Date:** October 31, 2026  
> **Auditor Role:** Senior Flutter Architect & Application Security Auditor  
> **Application Path:** `frontend/`  
> **Target Platforms:** Android (Primary), iOS, Web/Desktop (Ready)  
> **Flutter Version:** `3.11.4` | **Dart SDK:** `^3.11.4`

---

## 1. Application Entry Point & Runtime Initialization

The application entry point is located in `frontend/lib/main.dart`. The execution flow incorporates safety interceptors to handle uncaught asynchronous network drops from the remote cloud database:

```mermaid
sequenceDiagram
    autonumber
    participant Main as main() [runZonedGuarded]
    participant Flutter as Flutter Framework
    participant Dispatcher as PlatformDispatcher
    participant API as ApiService
    participant Provider as CompanyProvider
    participant Sync as SyncService
    participant UI as MaterialApp

    Main->>Flutter: WidgetsFlutterBinding.ensureInitialized()
    Main->>Flutter: FlutterError.onError = Intercept Socket/Connection Resets
    Main->>Dispatcher: PlatformDispatcher.instance.onError = Intercept VM Socket Resets
    Main->>API: initBaseUrl() & loadToken() from SharedPreferences
    Main->>Provider: initFromPrefs(apiService)
    Main->>Sync: initAutoSync() [Connectivity listener]
    Main->>UI: runApp(MultiProvider: [ApiService, CompanyProvider])
```

### Uncaught Error Interception
To prevent app crashes caused by idle TCP connection timeouts on mobile networks (`errno 104: Connection reset by peer`), `main.dart` implements:
1. `FlutterError.onError`: Checks `DatabaseHelper.isConnectionOrSocketError(exception)`. If detected, invokes `DatabaseHelper.resetPool()` and suppresses the crash.
2. `PlatformDispatcher.instance.onError`: Handles asynchronous Dart VM socket errors, returning `true` to signal handled status.
3. `WidgetsBindingObserver.didChangeAppLifecycleState`: On `AppLifecycleState.resumed`, executes `DatabaseHelper().pingCloudDatabase()` to revive dropped socket connections.

---

## 2. Navigation & Routing Architecture

### A. Routing Paradigm
The application uses **imperative routing** via `Navigator.push`, `Navigator.pushReplacement`, and `Navigator.pushAndRemoveUntil` with `MaterialPageRoute`. There is no centralized declarative router (such as `go_router`).

### B. Routing Decision Matrix on Startup (`MyApp.build`)
When `MaterialApp` boots, `Consumer<CompanyProvider>` determines the root screen:
1. **Unauthenticated (`apiService.token == null`):** Navigates to `LoginScreen`.
2. **Authenticated SuperAdmin (`company.isSuperAdmin`):** Navigates to `SuperAdminLandingScreen`.
3. **Authenticated Company User (`company.currentCompanyId != null`):** Navigates to `DashboardScreen`.
4. **Authenticated Without Active Company (`currentCompanyId == null`):** Navigates to `CompanySelectScreen(isFirstLogin: true)`.

---

## 3. Navigation Scaffolding & Sidebar Structure

The primary UI layout is encapsulated in `frontend/lib/widgets/custom_scaffold.dart` (`CustomScaffold`).

### A. Role-Based Navigation Drawer
The sidebar dynamically inspects `CompanyProvider` and permissions to filter menu entries:
- **SuperAdmin Section:** Displayed if `company.isSuperAdmin` is `true`. Contains *Super Admin Landing Page*, *Manage Organizations*, *Create Organization*, and *Global Home*.
- **Company Switching:** Displays *Switch Company* dialog if user has multiple companies or `isSuperAdmin`.
- **Operational Modules:**
  - *Dashboard* (`DashboardScreen`)
  - *HR & Employees* (`HrEmployeesScreen`): Requires `hr.employees.view` or `hr.attendance.view`
  - *Inventory & Stock* (`InventoryScreen`): Requires `inventory.products.view` or `purchases.view`
  - *Sales & Invoices* (`BillingScreen`): Requires `sales.invoices.view`
  - *Assets & Machinery* (`AssetManagementScreen`): Requires `assets.view`
  - *Daily Ledger* (`DailyLedgerScreen`): Requires `ledger.view`
  - *Settings & Config* (`ConfigScreen`): Requires `config.view`
- **User Profile & Logout:** Shows logged-in user profile chip, tenant status, and sign-out action.

### B. Screen-Level Access Control (`CustomScaffold`)
`CustomScaffold` accepts optional `requiredModule` and `requiredAction`. In `initState`, if specified, it evaluates:
```dart
if (!company.hasPermission(widget.requiredModule!, widget.requiredAction!)) {
  // Renders AccessDeniedScreen inline instead of widget.body
}
```

---

## 4. Complete Screen Inventory

The frontend codebase contains **33 screen widgets**:

| Module | Screen Class | File Path | Main Purpose | Data Access Channels | Related Tables |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Auth & Onboarding** | `LoginScreen` | `screens/login_screen.dart` | User credential authentication & token storage | REST `/auth/token`, `/auth/profile` | `users` |
| **Auth & Onboarding** | `CompanySelectScreen` | `screens/company_select_screen.dart` | Select active operating company or switch branch | REST `/organisations/{id}/companies` | `companies`, `organizations` |
| **System Admin / RBAC** | `SuperAdminLandingScreen`| `screens/admin/super_admin_landing_screen.dart` | Multi-tenant organization and company oversight | REST `/organisations`, `/companies` | `organizations`, `companies` |
| **System Admin / RBAC** | `OrganizationManagementScreen`| `screens/admin/organization_management_screen.dart` | Create, edit, suspend, and view organizations | REST `/organisations` | `organizations` |
| **System Admin / RBAC** | `CompanyManagementScreen`| `screens/admin/company_management_screen.dart` | Provision, edit, and configure company entities | REST `/companies` | `companies` |
| **System Admin / RBAC** | `UserManagementScreen`| `screens/admin/user_management_screen.dart` | System and company user provisioning & password reset | REST `/auth/users`, `/companies/{id}/users` | `users`, `user_roles` |
| **System Admin / RBAC** | `RoleManagementScreen`| `screens/admin/role_management_screen.dart` | Define system, organisation, and company roles | REST `/roles` | `roles`, `role_permissions` |
| **System Admin / RBAC** | `RolePermissionScreen`| `screens/admin/role_permission_screen.dart` | Assign granular permissions across modules & lookups | REST `/roles/{id}/permissions`, `/permissions` | `permissions`, `role_permissions` |
| **System Admin / RBAC** | `UserRoleAssignmentScreen`| `screens/admin/user_role_assignment_screen.dart` | Assign roles to users within specific company context | REST `/companies/{id}/user-roles`, `/user-roles` | `user_roles`, `users`, `roles` |
| **System Admin / RBAC** | `PermissionManagementScreen`| `screens/admin/permission_management_screen.dart` | Technical registry browser and sync triggers | REST `/permissions`, `/permissions/sync` | `permissions` |
| **System Admin / RBAC** | `AuditLogScreen` | `screens/admin/audit_log_screen.dart` | Inspect user action audit trails and timestamps | REST `/audit-logs` | `audit_logs` |
| **Dashboard** | `DashboardScreen` | `screens/dashboard_screen.dart` | Executive KPIs, cash flow, stock alerts, shortcuts | REST & Direct DB aggregates | `transactions`, `products`, `payrolls` |
| **HR & Payroll** | `HrEmployeesScreen` | `screens/hr_screen.dart` | Hub for Directory, Attendance, Payroll, and Job Work | REST `/hr/*` + Direct DB | `employees`, `attendances`, `payrolls` |
| **HR & Payroll** | `EmployeesTab` | `screens/employees_screen.dart` | Employee directory, wage rates, emergency contacts | REST `/hr/employees` | `employees` |
| **HR & Payroll** | `AttendanceViewScreen` | `screens/attendance_view_screen.dart` | Attendance calendar grid, permission hours tracking | REST `/hr/attendance` | `attendances` |
| **HR & Payroll** | `ProductionTab` | `screens/production_tab.dart` | Finished goods production entry & employee tagging | REST `/inventory/production` | `product_entries`, `products` |
| **Inventory & Purchase** | `InventoryScreen` | `screens/inventory_screen.dart` | Multi-tab container: Stock, Products, Purchases | REST `/inventory/*` | `products`, `raw_material_purchases` |
| **Inventory & Purchase** | `ProductScreen` | `screens/product_screen.dart` | Product catalog, unit configurations, HSN/GST rates | REST `/inventory/products`, `/config/units`| `products`, `product_types`, `units` |
| **Inventory & Purchase** | `PurchaseTab` | `screens/purchase_screen.dart` | Raw material procurement, weighbridge, vendor bills | REST `/inventory/raw_materials`, `/vendors` | `raw_material_purchases`, `vendors` |
| **Sales & Billing** | `BillingScreen` | `screens/billing_screen.dart` | Sales invoices and GST tax billing navigation | REST `/sales/*` | `invoices`, `gst_invoices`, `clients` |
| **Sales & Billing** | `SalesTab` | `screens/sales_screen.dart` | Standard invoices, client ledger, dispatch tracking | REST `/sales/invoices`, `/sales/clients` | `invoices`, `invoice_items`, `clients` |
| **Sales & Billing** | `InvoicesTab` (GST) | `screens/gst_invoice_screen.dart` | Formal GST e-invoicing, CGST/SGST/IGST breakdown | REST `/sales/invoices` + Direct DB | `gst_invoices`, `gst_invoice_items` |
| **Assets & Vehicles** | `AssetManagementScreen`| `screens/asset_management_screen.dart` | Fleet & factory machinery hub, maintenance alerts | Direct DB (`DatabaseHelper`) | `assets`, `vehicles`, `factory_assets` |
| **Assets & Vehicles** | `VehicleManagementScreen`| `screens/vehicle_management_screen.dart` | Vehicle records, fitness cert, insurance, trip logs | Direct DB (`DatabaseHelper`) | `vehicles`, `vehicle_documents` |
| **Assets & Vehicles** | `AssetVehicleDetailScreen`| `screens/asset_vehicle_detail_screen.dart` | Vehicle profile, maintenance history, expense log | Direct DB (`DatabaseHelper`) | `vehicles`, `vehicle_maintenance_records`|
| **Assets & Vehicles** | `FactoryManagementScreen`| `screens/factory_management_screen.dart` | Machinery directory, serial numbers, servicing | Direct DB (`DatabaseHelper`) | `factory_assets`, `factory_maintenance`|
| **Assets & Vehicles** | `AssetMachineDetailScreen`| `screens/asset_machine_detail_screen.dart` | Machine history, breakdown logs, spare part costs | Direct DB (`DatabaseHelper`) | `factory_assets`, `factory_maintenance`|
| **Assets & Vehicles** | `SparePartsManagementScreen`| `screens/spare_parts_management_screen.dart` | Spare parts catalog, machinery/vehicle mapping | Direct DB (`DatabaseHelper`) | `spare_parts`, `spare_part_categories` |
| **Accounts & Ledger** | `DailyLedgerScreen` | `screens/daily_ledger_screen.dart` | Day-book ledger, debit/credit journal, receipts | Direct DB (`TransactionService`) | `transactions`, `accounts` |
| **Accounts & Ledger** | `PaymentAccountScreen` | `screens/payment_account_screen.dart` | Bank accounts, petty cash registers, opening balance| Direct DB (`DatabaseHelper`) | `accounts` |
| **Settings & Config** | `ConfigScreen` | `screens/config_screen.dart` | System lookup management, units, conversion ratios | REST `/config/*` + Direct DB | `app_configurations`, `ratio_configs` |
| **General / Utility** | `AccessDeniedScreen` | `screens/access_denied_screen.dart` | Displays unauthorized notice when RBAC denies access | None (Pure UI widget) | None |
| **General / Utility** | `AccessSpecifierScreen` | `screens/access_specifier_screen.dart` | Legacy granular permission matrix (Deprecated) | REST `/permissions` | `permissions` |

---

## 5. State Management & Multi-Tenancy Architecture

### A. Provider Pattern
State management is implemented using `provider: ^6.1.5+1`.
The primary application-wide provider is `CompanyProvider` (`frontend/lib/providers/company_provider.dart`), which manages:
- `currentCompanyId` (active tenant ID)
- `currentCompanyName`
- `currentOrgId` & `currentOrgName`
- `currentUserRole` & `isSuperAdmin`
- `effectivePermissions` (`Set<String>`)

```mermaid
graph TD
    UserLogin["User Logs In (Token Received)"] --> FetchProfile["apiService.fetchUserProfile()"]
    FetchProfile --> SetContext["CompanyProvider.initFromPrefs()"]
    SetContext --> LoadPermissions["Fetch Effective Permissions for (User, Company)"]
    LoadPermissions --> CachePerms["Store Set<String> in CompanyProvider"]
    CachePerms --> UIUpdate["notifyListeners() updates MaterialApp UI"]
```

### B. Permission Verification Method (`CompanyProvider.hasPermission`)
```dart
bool hasPermission(String module, String action) {
  if (isSuperAdmin) return true;
  final code = "$module:$action".toLowerCase();
  final dotCode = "$module.$action".toLowerCase();
  return effectivePermissions.contains("*:*") ||
         effectivePermissions.contains(code) ||
         effectivePermissions.contains(dotCode) ||
         effectivePermissions.contains("$module:*");
}
```

---

## 6. Services & Business Logic Architecture

The frontend contains **9 dedicated services**:

```
frontend/lib/services/
├── api_service.dart          # 17,182 lines: REST HTTP + Direct DB execution
├── calculation_service.dart  # Piece-rate wages, overtime, GST rounding formulas
├── database_helper.dart      # Direct Cloud MySQL connection pool (930 lines)
├── invoice_service.dart      # GST invoice calculations, tax breakdowns, HSN aggregates
├── pdf_invoice_service.dart  # Thermal and A4 PDF rendering via 'pdf' & 'printing'
├── spare_parts_catalog.dart  # Machine & Vehicle spare parts taxonomy
├── sync_service.dart         # Offline sync engine, change log tables, dirty flags
├── transaction_service.dart  # Central Transaction Engine (debits, credits, accounts)
└── vm_expense_service.dart   # Vehicle & machinery operational expense logging
```

### Architectural Discovery: Hybrid Monolith `ApiService`
`ApiService` contains 17,182 lines and 208 methods. Analysis of the source code shows:
- **61 methods** perform HTTP REST requests via `http.get`, `http.post`, `http.put`, `http.delete` targeting the FastAPI backend.
- **225 methods** execute direct SQL statements (`SELECT`, `INSERT`, `UPDATE`, `DELETE`) via `DatabaseHelper().database`.
This means `ApiService` is functioning simultaneously as an HTTP REST client and a client-side Database Repository.

---

## 7. Form Validation & UI Lookup Patterns

### A. Form Validation
Forms utilize standard Flutter `GlobalKey<FormState>()` with `TextFormField(validator: ...)`.
Key validation patterns:
- Numbers/currency: Parsed via `double.tryParse()`, enforcing non-negative values.
- Phone numbers: Validated against 10-digit numeric patterns.
- Vehicle numbers: Converted to uppercase and checked for unique constraints before saving.

### B. Contextual Lookups (`ContextualLookupDropdown`)
Located at `frontend/lib/widgets/contextual_lookup_dropdown.dart`, this widget provides:
1. Dynamic retrieval of lookup options from `app_configurations` table by category (e.g., `Wage Type`, `Vehicle Type`, `Machine Category`, `Payment Mode`).
2. An inline `+ Add Value` button allowing users with `config.create` or `<module>.lookup.add` permission to create new lookup values on the fly without leaving the form.
3. Cache invalidation that automatically updates parent dropdown states upon saving.

---

## 8. Frontend Architectural Inconsistencies & Technical Debt

1. **Dual Data Access Security Flaw:** Client code embeds database credentials (`CloudDatabaseConfig` in `database_helper.dart`). Any extracted mobile binary exposes direct access to the production MySQL database.
2. **Missing Backend Abstraction for Assets & Accounting:** Vehicle Management, Factory Machinery, and the Daily Ledger communicate directly with MySQL rather than using FastAPI REST endpoints, leaving those operations outside backend logging, middleware, and backend RBAC enforcement.
3. **Monolithic `ApiService` Size:** At 17,182 lines, `api_service.dart` violates single responsibility principles and is difficult to maintain.
4. **Duplicate Screen Implementations:** `screens/access_specifier_screen.dart` is an obsolete permission editor that conflicts with the modern `screens/admin/role_permission_screen.dart`.

