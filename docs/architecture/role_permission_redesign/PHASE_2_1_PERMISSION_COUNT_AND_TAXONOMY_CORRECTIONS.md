# Phase 2.1: Permission Count & Taxonomy Corrections

**Author:** System Architecture Team  
**Date:** November 16, 2026  
**Status:** Architecture Correction & Validation  
**Target Repository:** `c:\ssms\Coir_mill-main`  

---

## 1. Resolution of the Permission Count Discrepancy

### 1.1 The Identified Discrepancy
In the initial Phase 2 draft, the master documentation stated a total of **78 permissions**, yet the individual module breakdown added up to **75**:
- HR: 11
- Purchases: 7
- Sales: 7
- Inventory: 6
- Production: 5
- Assets: 10
- Ledger: 10
- Settings: 12
- System: 7
$$\text{Sum} = 11 + 7 + 7 + 6 + 5 + 10 + 10 + 12 + 7 = 75 \ne 78$$

### 1.2 Root Cause Analysis
During early drafting, 3 permissions were inadvertently dropped from the module enumeration:
1. `inventory.adjustments.view` (Viewing historical stock shrinkage and count reconciliations).
2. `settings.lookups.view` (Viewing master dropdown lookup definitions as separate from managing them).
3. `assets.config.view` (Viewing asset category attribute configurations without having permission to alter dynamic schemas).

However, rather than arbitrarily adjusting numbers to reach 78, a comprehensive operational review was conducted against all actual workflows in the application.

### 1.3 The Corrected Architectural Scope
The review revealed that multiple critical business capabilities were bundled under overly broad `manage` permissions, creating severe security and operational risks:
- Recording an employee advance request was merged with disbursing money.
- Logging piece-rate Job Work was bundled into an ambiguous `manage` key without separating supervisor data entry from viewing.
- Vendor and customer onboarding were bundled with modifying credit terms.
- Manual stock count reconciliation was bundled with stock valuation.
- Asset document viewing, uploading, and deleting were combined into one key.
- Assigning user roles was combined with editing user profiles.
- Financial voucher reversal was combined with voucher creation.

By decomposing these bundled operations into true business capabilities while maintaining strict economy, the final validated catalog contains exactly **88 atomic, human-readable permissions** across the 9 modules:

$$\mathbf{16 (HR) + 8 (Purchases) + 8 (Sales) + 7 (Inventory) + 5 (Production) + 13 (Assets) + 10 (Ledger) + 14 (Settings) + 7 (System) = 88}$$

Every single permission in this 88-permission catalog maps directly to an active frontend screen/action and backend API endpoint.

---

## 2. Taxonomy Corrections & Unbundling Analysis

The table below details every broad permission that was unbundled, the security rationale, and the resulting specific permissions:

| Overly Broad Legacy Key | Functional Flaw / Security Risk | Unbundled New Permissions | Business Justification |
|---|---|---|---|
| `hr.advances.manage` | Allowed anyone who recorded a worker loan request to disburse cash immediately without supervisory approval. | 1. `hr.advances.view`<br/>2. `hr.advances.create`<br/>3. `hr.advances.disburse` | **Separation of Duties**: A supervisor can record the worker's loan request (`create`), but only the accountant or mill admin can release cash (`disburse`). |
| `hr.job_work.manage` | Combined viewing wage data, entering daily piece-rate units, editing, and deleting. | 1. `hr.job_work.view`<br/>2. `hr.job_work.create`<br/>3. `hr.job_work.edit`<br/>4. `hr.job_work.delete` | Shift foremen enter daily coir bundles pressed; managers review; deleting historical records is restricted to prevent fraud. |
| `purchases.vendors.manage` | Combined creating a new supplier with altering payment terms and bank details. | 1. `purchases.vendors.view`<br/>2. `purchases.vendors.create`<br/>3. `purchases.vendors.edit` | Purchasing officers can add new suppliers, but editing payment terms or bank accounts requires specific authority. |
| `sales.customers.manage` | Combined customer creation with modifying credit limits and outstanding receivables. | 1. `sales.customers.view`<br/>2. `sales.customers.create`<br/>3. `sales.customers.edit` | Sales reps can register customer contacts, but modifying credit limits requires management approval. |
| `assets.config.manage` | Forced technicians who just needed to check machine specs to hold schema administration rights. | 1. `assets.config.view`<br/>2. `assets.config.manage` | Field operators can inspect custom attributes; only engineers can add/remove dynamic fields. |
| `assets.documents.manage` | Combined viewing compliance documents with uploading and permanently deleting RC books and invoices. | 1. `assets.documents.view`<br/>2. `assets.documents.upload`<br/>3. `assets.documents.delete` | Technicians can view and upload service bills; deleting historical legal/insurance documents is strictly restricted. |
| `ledger.vouchers.delete` | Deleting a financial transaction in accounting is a reversal/contra action, not a hard delete. | `ledger.vouchers.reverse` | Renamed to accurately reflect the accounting workflow (creating a balancing reversal transaction in CTE). |
| `settings.users.edit` | Allowed user profile editors to elevate privileges by assigning `SuperAdmin` or `Admin` roles. | 1. `settings.users.edit`<br/>2. `settings.users.assign_role` | Modifying a user's phone number or name does not grant the power to elevate user roles. |
| `settings.lookups.manage` | Prevented standard users from viewing dropdown lists without admin privileges. | 1. `settings.lookups.view`<br/>2. `settings.lookups.manage` | Standard authenticated users can read lookups; only administrators can add/remove lookup values. |
| `inventory.adjustments.create` | Lacked an explicit read permission for stock reconciliation audits. | 1. `inventory.adjustments.view`<br/>2. `inventory.adjustments.create` | Auditors can inspect historical stock variance logs without being able to write adjustments. |

---

## 3. Strict Module Count Reconciliation

The definitive mathematical and operational reconciliation across all 9 modules is verified as follows:

| Module Code | Module Display Name | Final Atomic Permissions Count | Core Functional Subsections |
|---|---|:---:|---|
| `hr` | HR & Labor Management | **16** | Employees (4), Attendance (2), Job Work (4), Advances (3), Payroll (3) |
| `purchases` | Purchases & Suppliers | **8** | Vendors (3), Purchase Orders (4), Vendor Payments (1) |
| `sales` | Sales & Billing | **8** | Customers (3), Invoices & Dispatch (4), Receipts Collection (1) |
| `inventory` | Inventory & Warehouse | **7** | Stock (1), Item Master (1), Movements (1), Adjustments (2), Transfers (1), Valuation (1) |
| `production` | Coir Production & Processing | **5** | Processing Logs (4), Yield Analytics (1) |
| `assets` | Universal Asset Management | **13** | Register (4), Category Dynamic Schema (2), Maintenance (4), Documents (3) |
| `ledger` | Treasury & Daily Ledger | **10** | Daily Ledger (1), Vouchers (3), Accounts (2), Transfers (1), Reconciliation (1), Balance Sync (1), Reports Export (1) |
| `settings` | Settings & Master Config | **14** | Organization (2), Companies (3), Users (5), Roles (2), Lookups & Units (2) |
| `system` | Analytics & Administration | **7** | Dashboard (1), Reports (2), Audit Trail (2), Database Snapshots (2) |
| **TOTAL** | **SS Coir Account Manager** | **88** | **Validated Atomic Permissions** |

$$\sum \text{Permissions} = 16 + 8 + 8 + 7 + 5 + 13 + 10 + 14 + 7 = 88$$

---

## 4. Verification Against Nonexistent Functionality

Every permission in this catalog was cross-checked against backend FastAPI routers and Flutter screen widgets:
- **No speculative features**: Features not present in the codebase (e.g., automated taxation e-invoicing, biometric device sync, multi-currency conversion) were excluded.
- **Pure business capabilities**: No internal database columns, temporary lookup tables, or framework internals are exposed as permissions.
- **Accurate nomenclature**: Verbs match real accounting and factory actions (`calculate`, `disburse`, `collect`, `reconcile`, `reverse`, `mark`).
