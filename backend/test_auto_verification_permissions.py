"""
Automated Verification Suite for Automatic Verification Module Role Permission Configuration
Tests all 10 criteria specified in SS COIR ACCOUNT MANAGER specifications.
"""
import sys
import datetime
from sqlalchemy.orm import Session
from database import SessionLocal
import models
from rbac import RBACService, invalidate_permissions_cache
from services.verification_access_service import VerificationAccessService

def run_tests():
    db: Session = SessionLocal()
    reg_db: Session = db

    print("=====================================================================")
    print("RUNNING AUTOMATED VERIFICATION PERMISSION SUITE")
    print("=====================================================================\n")

    results = []

    def record_test(name: str, passed: bool, detail: str = ""):
        results.append((name, passed, detail))
        status_str = "[PASS]" if passed else "[FAIL]"
        print(f"{status_str} {name}: {detail}")

    try:
        # TEST 1: System-Level User - Both features automatically ON, no manual config required
        sys_user = db.query(models.User).filter(
            (models.User.is_global_admin == True) | (models.User.role == "SuperAdmin") | (models.User.id == 1)
        ).first()
        if sys_user:
            sys_access = VerificationAccessService.resolve_verification_module_access(
                db=db, reg_db=reg_db, current_user=sys_user, company_id=sys_user.company_id
            )
            t1_pass = (
                sys_access["can_access_verification_management"] is True and
                sys_access["can_access_governance_verification"] is True and
                sys_access["is_system_level"] is True and
                sys_access["access_tier"] == "system" and
                len(sys_access["assigned_tables"]) > 0
            )
            record_test(
                "Test 1: System-Level User Defaults",
                t1_pass,
                f"Management={sys_access['can_access_verification_management']}, Governance={sys_access['can_access_governance_verification']}, Tier={sys_access['access_tier']}"
            )
        else:
            record_test("Test 1: System-Level User Defaults", False, "No System-Level user found in DB")

        # TEST 2: Organisation-Level User - Independent control by Role Permission
        org_user = db.query(models.User).filter(
            models.User.role.ilike("%OrgAdmin%"),
            models.User.id != 1
        ).first()
        if not org_user:
            org_user = db.query(models.User).filter(
                models.User.username == "saravanan"
            ).first()

        if org_user:
            org_access = VerificationAccessService.resolve_verification_module_access(
                db=db, reg_db=reg_db, current_user=org_user, company_id=org_user.company_id
            )
            record_test(
                "Test 2: Organisation-Level User Access Resolution",
                org_access["is_organisation_level"] is True,
                f"is_org={org_access['is_organisation_level']}, can_manage={org_access['can_access_verification_management']}, can_gov={org_access['can_access_governance_verification']}"
            )
        else:
            record_test("Test 2: Organisation-Level User Access Resolution", False, "No Org user found")

        # TEST 3: Company-Level User without assignment - BOTH OFF BY DEFAULT
        comp_user = db.query(models.User).filter(
            models.User.role.in_(["User", "Staff", "Supervisor"]),
            models.User.id.notin_([1, 16])
        ).first()
        if not comp_user:
            comp_user = db.query(models.User).filter(models.User.id == 132).first()

        # Temporarily ensure user has no policies
        test_uid = comp_user.id
        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.user_id == test_uid
        ).delete()
        db.commit()
        invalidate_permissions_cache()

        comp_access_no_assign = VerificationAccessService.resolve_verification_module_access(
            db=db, reg_db=reg_db, current_user=comp_user, company_id=comp_user.company_id
        )
        t3_pass = (
            comp_access_no_assign["can_access_verification_management"] is False and
            comp_access_no_assign["can_access_governance_verification"] is False and
            comp_access_no_assign["is_assignment_derived"] is False
        )
        record_test(
            "Test 3: Company-Level User Default OFF",
            t3_pass,
            f"User {test_uid}: Management={comp_access_no_assign['can_access_verification_management']}, Governance={comp_access_no_assign['can_access_governance_verification']}"
        )

        # TEST 4: Company-Level User ASSIGNED AS VERIFIER -> Governance auto ON, Management strictly OFF
        # Create test policy
        now_utc = datetime.datetime.utcnow()
        test_policy = models.VerificationPolicy(
            rule_name="TEST_AUTO_VERIF_POLICY_1",
            scope_level="process",
            target_module="hr",
            parent_section="hr",
            target_sections=json_str(["hr"]),
            target_processes=json_str(["employee_registration"]),
            status="active",
            verification_required=True,
            is_infinite=True,
            start_date_time=now_utc - datetime.timedelta(days=1),
            company_id=comp_user.company_id or 1032,
            organisation_id=comp_user.organization_id or 1031,
            policy_version=1,
            created_by=sys_user.id
        )
        db.add(test_policy)
        db.flush()

        test_verifier = models.VerificationPolicyVerifier(
            policy_id=test_policy.id,
            user_id=test_uid
        )
        db.add(test_verifier)
        db.commit()
        invalidate_permissions_cache()

        comp_access_assigned = VerificationAccessService.resolve_verification_module_access(
            db=db, reg_db=reg_db, current_user=comp_user, company_id=comp_user.company_id
        )
        t4_pass = (
            comp_access_assigned["can_access_verification_management"] is False and
            comp_access_assigned["can_access_governance_verification"] is True and
            comp_access_assigned["is_assignment_derived"] is True and
            "employees" in comp_access_assigned["assigned_tables"]
        )
        record_test(
            "Test 4: Company User Assigned As Verifier (Auto ON for Governance, OFF for Management)",
            t4_pass,
            f"Management={comp_access_assigned['can_access_verification_management']}, Governance={comp_access_assigned['can_access_governance_verification']}, Derived={comp_access_assigned['is_assignment_derived']}, Tables={comp_access_assigned['assigned_tables']}"
        )

        # TEST 5: Assigned Scope Enforcement - Can act on assigned table, CANNOT act on unassigned table
        can_act_assigned = VerificationAccessService.can_user_act_on_table(comp_access_assigned, "employees")
        can_act_unassigned = VerificationAccessService.can_user_act_on_table(comp_access_assigned, "sales_orders")
        t5_pass = can_act_assigned is True and can_act_unassigned is False
        record_test(
            "Test 5: Assigned Scope Boundary Enforcement",
            t5_pass,
            f"Can act on assigned 'employees': {can_act_assigned}, Can act on unassigned 'sales_orders': {can_act_unassigned}"
        )

        # TEST 6: Multiple Active Assignments - Independent handling
        test_policy_2 = models.VerificationPolicy(
            rule_name="TEST_AUTO_VERIF_POLICY_2",
            scope_level="process",
            target_module="inventory",
            parent_section="inventory",
            target_sections=json_str(["inventory"]),
            target_processes=json_str(["stock_adjustment"]),
            status="active",
            verification_required=True,
            is_infinite=True,
            start_date_time=now_utc - datetime.timedelta(days=1),
            company_id=comp_user.company_id or 1032,
            organisation_id=comp_user.organization_id or 1031,
            policy_version=1,
            created_by=sys_user.id
        )
        db.add(test_policy_2)
        db.flush()
        db.add(models.VerificationPolicyVerifier(policy_id=test_policy_2.id, user_id=test_uid))
        db.commit()
        invalidate_permissions_cache()

        comp_access_multi = VerificationAccessService.resolve_verification_module_access(
            db=db, reg_db=reg_db, current_user=comp_user, company_id=comp_user.company_id
        )
        t6_pass = (
            "employees" in comp_access_multi["assigned_tables"] and
            ("inventory_adjustments" in comp_access_multi["assigned_tables"] or "inventory" in comp_access_multi["assigned_sections"])
        )
        record_test(
            "Test 6: Multiple Active Assignments Aggregated",
            t6_pass,
            f"Sections={comp_access_multi['assigned_sections']}, Tables count={len(comp_access_multi['assigned_tables'])}"
        )

        # TEST 7: Revocation of ONE assignment leaves remaining active assignment intact
        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == test_policy.id,
            models.VerificationPolicyVerifier.user_id == test_uid
        ).delete()
        db.commit()
        invalidate_permissions_cache()

        comp_access_partial_revoke = VerificationAccessService.resolve_verification_module_access(
            db=db, reg_db=reg_db, current_user=comp_user, company_id=comp_user.company_id
        )
        can_act_p1_after = VerificationAccessService.can_user_act_on_table(comp_access_partial_revoke, "employees")
        can_act_p2_after = VerificationAccessService.can_user_act_on_table(comp_access_partial_revoke, "inventory_adjustments")
        t7_pass = (
            comp_access_partial_revoke["can_access_governance_verification"] is True and
            can_act_p1_after is False and
            can_act_p2_after is True
        )
        record_test(
            "Test 7: Partial Assignment Revocation",
            t7_pass,
            f"Still can access Governance={comp_access_partial_revoke['can_access_governance_verification']}, Revoked 'employees'={can_act_p1_after}, Retained 'inventory_adjustments'={can_act_p2_after}"
        )

        # TEST 8: Expired Assignment - Automatically removes access when expired
        test_policy_2.is_infinite = False
        test_policy_2.end_date_time = now_utc - datetime.timedelta(hours=2) # Expired 2 hours ago
        db.commit()
        invalidate_permissions_cache()

        comp_access_expired = VerificationAccessService.resolve_verification_module_access(
            db=db, reg_db=reg_db, current_user=comp_user, company_id=comp_user.company_id
        )
        t8_pass = (
            comp_access_expired["can_access_governance_verification"] is False and
            len(comp_access_expired["assigned_tables"]) == 0
        )
        record_test(
            "Test 8: Automatic Revocation on Assignment Expiry",
            t8_pass,
            f"Governance after expiry={comp_access_expired['can_access_governance_verification']}, Tables={comp_access_expired['assigned_tables']}"
        )

        # Clean up test policies
        db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id.in_([test_policy.id, test_policy_2.id])
        ).delete()
        db.query(models.VerificationPolicy).filter(
            models.VerificationPolicy.id.in_([test_policy.id, test_policy_2.id])
        ).delete()
        db.commit()
        invalidate_permissions_cache()

        # TEST 9: Inactive user account check - Denies all access
        comp_user.status = "Inactive"
        comp_user.is_active = False
        db.commit()
        invalidate_permissions_cache()

        inactive_access = VerificationAccessService.resolve_verification_module_access(
            db=db, reg_db=reg_db, current_user=comp_user, company_id=comp_user.company_id
        )
        t9_pass = (
            inactive_access["can_access_verification_management"] is False and
            inactive_access["can_access_governance_verification"] is False and
            inactive_access["access_tier"] == "none"
        )
        # Restore user status
        comp_user.status = "Active"
        comp_user.is_active = True
        db.commit()
        invalidate_permissions_cache()

        record_test(
            "Test 9: Inactive User Account Blocked",
            t9_pass,
            f"Inactive access: Management={inactive_access['can_access_verification_management']}, Governance={inactive_access['can_access_governance_verification']}, Tier={inactive_access['access_tier']}"
        )

        # TEST 10: Company Role Permissions in DB are strictly FREE of verification perms
        company_roles = db.query(models.Role).filter(models.Role.scope == "company").all()
        c_role_ids = [r.id for r in company_roles]
        stray_perms = db.query(models.RolePermission).filter(
            models.RolePermission.role_id.in_(c_role_ids),
            models.RolePermission.permission_id.in_(
                db.query(models.Permission.id).filter(
                    (models.Permission.permission_code.like('%verification%')) |
                    (models.Permission.permission_code.like('%governance%'))
                )
            )
        ).count()
        t10_pass = (stray_perms == 0)
        record_test(
            "Test 10: Company Roles DB Cleanliness (Zero persisted verification perms on company roles)",
            t10_pass,
            f"Stray permissions count on company roles: {stray_perms}"
        )

    finally:
        db.close()

    total_passed = sum(1 for _, p, _ in results if p)
    print("\n=====================================================================")
    print(f"TEST SUITE COMPLETE: {total_passed}/{len(results)} PASSED")
    print("=====================================================================")
    return total_passed == len(results)

def json_str(val):
    import json
    return json.dumps(val)

if __name__ == "__main__":
    success = run_tests()
    sys.exit(0 if success else 1)
