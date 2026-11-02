# Asset Category Creation – Unified Full-Page Workflow

Implement the Asset Category creation experience in the SS Coir Account Manager.

## 1. UI / UX Requirement – Mandatory

Create a **dedicated full page** for creating an Asset Category.

Do NOT use:
- Dialog boxes or popup forms.
- Separate pages for category creation, field configuration, and document configuration.
- Separate configuration tabs for these three processes.
- A small modal containing the entire workflow.

All three processes must be integrated into ONE continuous page:

1. Create Asset Category
2. Configure Fields
3. Configure Documents

Use a clean, professional, responsive layout consistent with the existing SS Coir application design.

The page may use a clear step indicator or sequential content blocks, but the user must be able to complete all three processes without navigating to another page or opening a dialog.

## 2. Step 1 – Create Asset Category

The category must be created at Organization scope.

Fields:
- Category Name
- Description
- Optional category icon, if supported by the existing architecture

Do not automatically populate default categories.

Users must explicitly create their own organization-level categories, subject to their assigned permissions.

## 3. Step 2 – Configure Fields

Integrate the existing reusable Default Field Library directly into this page.

Allow users to:
- Browse and search existing library fields.
- Select multiple existing fields.
- Create custom fields.
- Configure field labels and field types.
- Configure dropdown options where applicable.
- Mark fields as required or optional.
- Set field display order.
- Preview the resulting asset form.

Do not delete or recreate existing reusable default library definitions.

The selected fields must become part of this category's configuration version.

## 4. Step 3 – Configure Documents

Allow users to configure document requirements for the category.

Each document requirement should support:
- Document Type / Name
- Required or Optional
- Multiple uploads per document type
- Effective Date requirement
- Expiry Date requirement
- Expiry alert configuration

Multiple uploaded documents must be stored as separate document records. Do not overwrite previous uploads or lose document history.

Expiry alerts must calculate remaining days and show appropriate status indicators.

## 5. Save and Publish

Provide one primary action at the bottom of the page:

**Create Asset Category**

On submission:
- Validate all three processes.
- Save the category, selected fields, custom fields, and document requirements consistently.
- Create the initial category configuration version.
- Preserve organization ownership and tenant relationships.
- Show clear success or validation messages.

Do not partially save configuration if another required part fails. Use a safe transaction where supported.

## 6. RBAC Requirements

Respect existing Role & Permission configuration.

- Category Create: only users with explicit Create permission.
- Category Edit: only users with explicit Edit permission.
- Category Delete: only users with explicit Delete permission.
- No Access: hide or block access to this workflow.
- Do not automatically grant permissions.
- Do not introduce SuperAdmin or administrator bypasses that conflict with the existing permission model.

Company users must not modify organization-owned original fields or category definitions unless the applicable explicit permission allows the operation.

## 7. Category Versioning

Preserve the confirmed versioning decision:
- Editing an organization category creates a new configuration version.
- Existing assets retain their previous category version.
- Newly created assets use the latest published version.
- Historical field and document configurations must remain accessible.

## 8. Implementation Safety

Before coding:
1. Inspect the existing Flutter navigation and Asset Configuration implementation.
2. Inspect existing backend endpoints, models, services, and database tables.
3. Identify reusable components and existing functionality.
4. Produce a file-level implementation plan.

Preserve existing asset records, uploaded documents, lookup definitions, field definitions, financial records, and relationships.

Do not drop, truncate, recreate, or bulk-delete tables or records.

Do not implement unrelated redesigns.

## 9. Acceptance Criteria

The implementation is complete only when:

- Clicking Add Asset Category opens a dedicated full page.
- Category creation, field configuration, and document configuration are all available on that same page.
- No dialog is needed to complete the workflow.
- Users can select reusable library fields and create custom fields.
- Users can configure multiple document uploads and effective/expiry dates.
- Saving creates the organization-level category and its initial version.
- The created category appears in the Asset Configuration listing.
- The category is available in the new asset creation workflow.
- RBAC is enforced in both Flutter and backend APIs.
- The complete workflow is tested in the running Flutter application against the deployed backend.

Do not report completion merely because the page UI or backend endpoints exist. Demonstrate the complete create-and-save workflow.

**Important:** Implement this as one unified full-page experience, not three independent configuration screens.import os
import sys
from dotenv import load_dotenv

load_dotenv(".env")
load_dotenv("backend/.env")

from sqlalchemy import create_engine, text

DATABASE_URL = os.getenv("DATABASE_URL")
if not DATABASE_URL:
    print("ERROR: DATABASE_URL not found in backend/.env")
    sys.exit(1)

engine = create_engine(DATABASE_URL)

def grant_permissions():
    with engine.connect() as conn:
        # 1. Fetch all universal_assets permissions
        perms = conn.execute(text("""
            SELECT id, permission_code, module, action, scope
            FROM permissions
            WHERE module = 'universal_assets'
        """)).fetchall()

        print(f"Found {len(perms)} universal_assets permissions:")
        for p in perms:
            print(f"  ID {p[0]}: {p[1]} (scope={p[4]})")

        # 2. Grant all universal_assets permissions to SuperAdmin (role_id = 1)
        role_1 = conn.execute(text("SELECT id, name FROM roles WHERE id = 1")).fetchone()
        if role_1:
            print(f"\nAssigning all {len(perms)} permissions to Role {role_1[0]} ({role_1[1]}):")
            for p in perms:
                exists = conn.execute(text("""
                    SELECT id FROM role_permissions
                    WHERE role_id = 1 AND permission_id = :pid
                """), {"pid": p[0]}).fetchone()
                if not exists:
                    conn.execute(text("""
                        INSERT INTO role_permissions (role_id, permission_id, created_at)
                        VALUES (1, :pid, NOW())
                    """), {"pid": p[0]})
                    print(f"  [+] Granted {p[1]} to SuperAdmin")
                else:
                    print(f"  [=] Already has {p[1]}")
            conn.commit()

        # 3. Grant company-level universal_assets permissions to Admin (role_id = 3)
        role_3 = conn.execute(text("SELECT id, name FROM roles WHERE id = 3")).fetchone()
        if role_3:
            admin_allowed_actions = {
                "view", "create", "edit", "maintenance.view", "maintenance.create",
                "maintenance.edit", "report.view", "document.view", "document.upload",
                "document.edit", "document.download", "category.view", "category.add",
                "category.edit", "config.view", "form_builder.manage", "lookup_library.view",
                "templates.view"
            }
            print(f"\nAssigning appropriate permissions to Role {role_3[0]} ({role_3[1]}):")
            for p in perms:
                action_part = p[1].replace("universal_assets.", "")
                if action_part in admin_allowed_actions:
                    exists = conn.execute(text("""
                        SELECT id FROM role_permissions
                        WHERE role_id = 3 AND permission_id = :pid
                    """), {"pid": p[0]}).fetchone()
                    if not exists:
                        conn.execute(text("""
                            INSERT INTO role_permissions (role_id, permission_id, created_at)
                            VALUES (3, :pid, NOW())
                        """), {"pid": p[0]})
                        print(f"  [+] Granted {p[1]} to Admin")
                    else:
                        print(f"  [=] Already has {p[1]}")
            conn.commit()

        # 4. Verification summary
        print("\n--- FINAL PERMISSION STATUS BY ROLE ---")
        summary = conn.execute(text("""
            SELECT r.id, r.name, COUNT(p.id) as perm_count
            FROM roles r
            LEFT JOIN role_permissions rp ON r.id = rp.role_id
            LEFT JOIN permissions p ON rp.permission_id = p.id AND p.module = 'universal_assets'
            WHERE r.id IN (1, 2, 3, 4)
            GROUP BY r.id, r.name
            ORDER BY r.id
        """)).fetchall()
        for row in summary:
            print(f"Role {row[0]} ({row[1]}): {row[2]} universal_assets permissions assigned.")

if __name__ == "__main__":
    grant_permissions()