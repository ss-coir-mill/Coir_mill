"""
Automated Verification Suite for Hierarchical Role Permission Delegation
Tests all 10 scenarios specified in SS COIR ACCOUNT MANAGER specifications.
"""
import sys
import datetime
from sqlalchemy.orm import Session
from fastapi import HTTPException
from database import SessionLocal
import models
import registry_schemas as schemas
from rbac import RBACService, invalidate_permissions_cache
from routers.role_router import update_role_permissions
from routers.organisation_router import list_system_permissions

def run_tests():
    db: Session = SessionLocal()
    reg_db: Session = db

    print("=====================================================================")
    print("RUNNING HIERARCHICAL PERMISSION DELEGATION TEST SUITE")
    print("=====================================================================\n")

    results = []

    def record_test(name: str, passed: bool, detail: str = ""):
        results.append((name, passed, detail))
        status_str = "[PASS]" if passed else "[FAIL]"
        print(f"{status_str} {name}: {detail}")

    # Track created test entities for clean teardown
    created_user_ids = []
    created_role_ids = []

    try:
        # Initial cleanup of any leftover test entities
        existing_test_roles = db.query(models.Role).filter(models.Role.code.like("test_deleg_%")).all()
        if existing_test_roles:
            role_ids = [r.id for r in existing_test_roles]
            db.query(models.RolePermission).filter(models.RolePermission.role_id.in_(role_ids)).delete(synchronize_session=False)
            db.query(models.UserRole).filter(models.UserRole.role_id.in_(role_ids)).delete(synchronize_session=False)
            db.query(models.Role).filter(models.Role.id.in_(role_ids)).delete(synchronize_session=False)

        existing_test_users = db.query(models.User).filter(models.User.username.like("test_deleg_%")).all()
        if existing_test_users:
            user_ids = [u.id for u in existing_test_users]
            db.query(models.UserRole).filter(models.UserRole.user_id.in_(user_ids)).delete(synchronize_session=False)
            db.query(models.User).filter(models.User.id.in_(user_ids)).delete(synchronize_session=False)
        db.commit()

        # Find System Admin (SuperAdmin)
        admin_user = db.query(models.User).filter(
            (models.User.is_global_admin == True) | (models.User.role == "SuperAdmin") | (models.User.id == 1)
        ).first()
        if not admin_user:
            print("ERROR: No system admin found in database.")
            return False

        # Identify required permission objects
        emp_view_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "hr.employees.view"
        ).first()
        role_manage_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "settings.roles.manage"
        ).first()
        role_view_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "settings.roles.view"
        ).first()
        payroll_view_perm = db.query(models.Permission).filter(
            models.Permission.permission_code == "hr.payroll.view"
        ).first()
        sales_view_perm = db.query(models.Permission).filter(
            models.Permission.permission_code.like("%sales%view%")
        ).first()

        assert emp_view_perm, "hr.employees.view permission not found"
        assert role_manage_perm, "settings.roles.manage permission not found"
        assert payroll_view_perm, "hr.payroll.view permission not found"
        assert sales_view_perm, "sales view permission not found"

        org_id = admin_user.organization_id or 1031
        comp_id = admin_user.company_id or 1032

        # -------------------------------------------------------------
        # Create Test Roles: Role 1 (for User 1), Role 2 (for User 2), Role 3 (for User 3)
        # -------------------------------------------------------------
        test_role_1 = models.Role(
            name="TEST_DELEGATION_ROLE_1",
            code="test_deleg_role_1",
            scope="company",
            organisation_id=org_id,
            company_id=comp_id,
            status="Active"
        )
        test_role_2 = models.Role(
            name="TEST_DELEGATION_ROLE_2",
            code="test_deleg_role_2",
            scope="company",
            organisation_id=org_id,
            company_id=comp_id,
            status="Active"
        )
        test_role_3 = models.Role(
            name="TEST_DELEGATION_ROLE_3",
            code="test_deleg_role_3",
            scope="company",
            organisation_id=org_id,
            company_id=comp_id,
            status="Active"
        )
        db.add_all([test_role_1, test_role_2, test_role_3])
        db.flush()
        created_role_ids.extend([test_role_1.id, test_role_2.id, test_role_3.id])

        # -------------------------------------------------------------
        # Create Test Users: User 1, User 2, User 3, and User Without Roles
        # -------------------------------------------------------------
        user_1 = models.User(
            username="test_deleg_user_1",
            email="deleg1@ssms.test",
            password_hash="test",
            role="TEST_DELEGATION_ROLE_1",
            status="Active",
            is_active=True,
            organization_id=org_id,
            company_id=comp_id
        )
        user_2 = models.User(
            username="test_deleg_user_2",
            email="deleg2@ssms.test",
            password_hash="test",
            role="TEST_DELEGATION_ROLE_2",
            status="Active",
            is_active=True,
            organization_id=org_id,
            company_id=comp_id
        )
        user_3 = models.User(
            username="test_deleg_user_3",
            email="deleg3@ssms.test",
            password_hash="test",
            role="TEST_DELEGATION_ROLE_3",
            status="Active",
            is_active=True,
            organization_id=org_id,
            company_id=comp_id
        )
        user_no_role = models.User(
            username="test_deleg_user_norole",
            email="norole@ssms.test",
            password_hash="test",
            role="User",
            status="Active",
            is_active=True,
            organization_id=org_id,
            company_id=comp_id
        )
        db.add_all([user_1, user_2, user_3, user_no_role])
        db.flush()
        created_user_ids.extend([user_1.id, user_2.id, user_3.id, user_no_role.id])

        # Assign UserRoles in DB
        ur_1 = models.UserRole(user_id=user_1.id, role_id=test_role_1.id, organization_id=org_id, company_id=comp_id, status="Active", is_active=True)
        ur_2 = models.UserRole(user_id=user_2.id, role_id=test_role_2.id, organization_id=org_id, company_id=comp_id, status="Active", is_active=True)
        ur_3 = models.UserRole(user_id=user_3.id, role_id=test_role_3.id, organization_id=org_id, company_id=comp_id, status="Active", is_active=True)
        db.add_all([ur_1, ur_2, ur_3])
        db.commit()
        invalidate_permissions_cache()

        # =============================================================
        # SCENARIO 1: Admin grants Employee Details + Role Permission to User 1 (Allowed)
        # =============================================================
        u1_perm_ids = [emp_view_perm.id, role_manage_perm.id]
        if role_view_perm:
            u1_perm_ids.append(role_view_perm.id)

        update_res_1 = update_role_permissions(
            role_id=test_role_1.id,
            data=schemas.RolePermissionsUpdate(permission_ids=u1_perm_ids),
            current_user=admin_user,
            reg_db=db
        )
        t1_pass = update_res_1.get("status") == "success"
        record_test("Scenario 1: Admin grants Employee Details + Role Permission to User 1", t1_pass, f"Granted {len(u1_perm_ids)} permissions")

        # =============================================================
        # SCENARIO 2: User 1 views Role Permission -> ONLY those permissions appear
        # =============================================================
        invalidate_permissions_cache()
        user_1_available_perms = list_system_permissions(
            include_inactive=False,
            current_user=user_1,
            reg_db=db
        )
        u1_available_ids = {p.id for p in user_1_available_perms}
        t2_pass = (
            emp_view_perm.id in u1_available_ids and
            role_manage_perm.id in u1_available_ids and
            payroll_view_perm.id not in u1_available_ids and
            sales_view_perm.id not in u1_available_ids and
            u1_available_ids == set(u1_perm_ids)
        )
        record_test(
            "Scenario 2: User 1 views Role Permission (Only possessed permissions appear)",
            t2_pass,
            f"Expected {set(u1_perm_ids)}, Got {u1_available_ids}"
        )

        # =============================================================
        # SCENARIO 3: User 1 grants Employee Details + Role Permission to User 2 (Allowed)
        # =============================================================
        u2_perm_ids = [emp_view_perm.id, role_manage_perm.id]
        update_res_2 = update_role_permissions(
            role_id=test_role_2.id,
            data=schemas.RolePermissionsUpdate(permission_ids=u2_perm_ids),
            current_user=user_1,
            reg_db=db
        )
        t3_pass = update_res_2.get("status") == "success"
        record_test("Scenario 3: User 1 grants Employee Details to User 2", t3_pass, f"Granted {len(u2_perm_ids)} permissions")

        # =============================================================
        # SCENARIO 4: User 1 attempts to grant Payroll to User 2 (Rejected)
        # =============================================================
        try:
            update_role_permissions(
                role_id=test_role_2.id,
                data=schemas.RolePermissionsUpdate(permission_ids=[emp_view_perm.id, payroll_view_perm.id]),
                current_user=user_1,
                reg_db=db
            )
            t4_pass = False
            detail_4 = "Expected 403 Forbidden, but assignment succeeded"
        except HTTPException as e:
            t4_pass = (e.status_code == 403 and "Privilege escalation detected" in str(e.detail))
            detail_4 = f"Correctly rejected with HTTP {e.status_code}: {e.detail}"
        record_test("Scenario 4: User 1 grants Payroll to User 2 (Rejected)", t4_pass, detail_4)

        # =============================================================
        # SCENARIO 5: User 2 grants Employee Details to User 3 (Allowed)
        # =============================================================
        invalidate_permissions_cache()
        update_res_3 = update_role_permissions(
            role_id=test_role_3.id,
            data=schemas.RolePermissionsUpdate(permission_ids=[emp_view_perm.id]),
            current_user=user_2,
            reg_db=db
        )
        t5_pass = update_res_3.get("status") == "success"
        record_test("Scenario 5: User 2 grants Employee Details to User 3 (Allowed)", t5_pass, "Delegated [hr.employees.view]")

        # =============================================================
        # SCENARIO 6: User 2 attempts to grant Sales to User 3 (Rejected)
        # =============================================================
        try:
            update_role_permissions(
                role_id=test_role_3.id,
                data=schemas.RolePermissionsUpdate(permission_ids=[emp_view_perm.id, sales_view_perm.id]),
                current_user=user_2,
                reg_db=db
            )
            t6_pass = False
            detail_6 = "Expected 403 Forbidden, but assignment succeeded"
        except HTTPException as e:
            t6_pass = (e.status_code == 403 and "Privilege escalation detected" in str(e.detail))
            detail_6 = f"Correctly rejected with HTTP {e.status_code}: {e.detail}"
        record_test("Scenario 6: User 2 grants Sales to User 3 (Rejected)", t6_pass, detail_6)

        # =============================================================
        # SCENARIO 7: User without Role Permission opens the screen (Access Denied)
        # =============================================================
        try:
            list_system_permissions(
                include_inactive=False,
                current_user=user_no_role,
                reg_db=db
            )
            t7_pass = False
            detail_7 = "Expected 403 Forbidden, but permissions were returned"
        except HTTPException as e:
            t7_pass = (e.status_code == 403 and "Access Denied" in str(e.detail))
            detail_7 = f"Correctly rejected with HTTP {e.status_code}: {e.detail}"
        record_test("Scenario 7: User without Role Permission opens screen (Access Denied)", t7_pass, detail_7)

        # =============================================================
        # SCENARIO 8: User manually submits an unauthorized permission ID (Backend rejects it)
        # =============================================================
        try:
            # User 1 attempts to submit arbitrary ID 999999 or unheld permission ID
            update_role_permissions(
                role_id=test_role_2.id,
                data=schemas.RolePermissionsUpdate(permission_ids=[emp_view_perm.id, 999999]),
                current_user=user_1,
                reg_db=db
            )
            t8_pass = False
            detail_8 = "Expected 403 or 400 error, but call succeeded"
        except HTTPException as e:
            t8_pass = (e.status_code in (400, 403))
            detail_8 = f"Correctly rejected with HTTP {e.status_code}: {e.detail}"
        record_test("Scenario 8: User manually submits unauthorized ID (Backend rejects it)", t8_pass, detail_8)

        # =============================================================
        # SCENARIO 9: User attempts to manage role outside permitted scope (Access Denied)
        # =============================================================
        system_role = db.query(models.Role).filter(models.Role.scope == "system").first()
        if not system_role:
            # Fallback to role 1
            system_role = db.query(models.Role).filter(models.Role.id == 1).first()

        try:
            update_role_permissions(
                role_id=system_role.id,
                data=schemas.RolePermissionsUpdate(permission_ids=[emp_view_perm.id]),
                current_user=user_1,
                reg_db=db
            )
            t9_pass = False
            detail_9 = "Expected 403 Forbidden on system role, but call succeeded"
        except HTTPException as e:
            t9_pass = (e.status_code == 403)
            detail_9 = f"Correctly rejected with HTTP {e.status_code}: {e.detail}"
        record_test("Scenario 9: Manage role outside permitted scope (Access Denied)", t9_pass, detail_9)

        # =============================================================
        # SCENARIO 10: Parent permission is revoked -> Delegated permissions revalidated
        # =============================================================
        # Revoke Employee Details from User 1
        db.query(models.RolePermission).filter(
            models.RolePermission.role_id == test_role_1.id,
            models.RolePermission.permission_id == emp_view_perm.id
        ).delete()
        db.commit()
        invalidate_permissions_cache()

        # Check User 1 grantable permissions now
        u1_grantable_after = RBACService.get_user_grantable_permission_ids(db, user_1, comp_id)
        u1_can_still_grant_emp = emp_view_perm.id in u1_grantable_after

        # User 1 now attempts to grant Employee Details again -> MUST BE REJECTED
        try:
            update_role_permissions(
                role_id=test_role_2.id,
                data=schemas.RolePermissionsUpdate(permission_ids=[emp_view_perm.id]),
                current_user=user_1,
                reg_db=db
            )
            t10_revoked_blocked = False
        except HTTPException as e:
            t10_revoked_blocked = (e.status_code == 403 and "Privilege escalation detected" in str(e.detail))

        t10_pass = (not u1_can_still_grant_emp and t10_revoked_blocked)
        record_test(
            "Scenario 10: Parent permission revoked -> Delegated permissions revalidated",
            t10_pass,
            f"User 1 possesses emp_view: {u1_can_still_grant_emp}, Grant blocked: {t10_revoked_blocked}"
        )

    finally:
        # Clean up test entities from DB
        try:
            db.rollback()
            if created_role_ids:
                db.query(models.RolePermission).filter(models.RolePermission.role_id.in_(created_role_ids)).delete(synchronize_session=False)
                db.query(models.UserRole).filter(models.UserRole.role_id.in_(created_role_ids)).delete(synchronize_session=False)
            if created_user_ids:
                db.query(models.UserRole).filter(models.UserRole.user_id.in_(created_user_ids)).delete(synchronize_session=False)
                db.query(models.User).filter(models.User.id.in_(created_user_ids)).delete(synchronize_session=False)
            if created_role_ids:
                db.query(models.Role).filter(models.Role.id.in_(created_role_ids)).delete(synchronize_session=False)
            db.commit()
            invalidate_permissions_cache()
        except Exception as ex:
            print(f"Teardown notice: {ex}")
        finally:
            db.close()

    total_passed = sum(1 for _, p, _ in results if p)
    print("\n=====================================================================")
    print(f"TEST SUITE COMPLETE: {total_passed}/{len(results)} PASSED")
    print("=====================================================================\n")
    return total_passed == len(results)

if __name__ == "__main__":
    success = run_tests()
    sys.exit(0 if success else 1)
