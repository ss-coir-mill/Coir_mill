import sys
import json
import urllib.request
import urllib.parse
from sqlalchemy import text, inspect
import database
import models
import auth
from rbac import RBACService

def run_verification():
    print("=====================================================================")
    print("RUNNING FRESH INSTALLATION VERIFICATION SUITE")
    print("=====================================================================")
    results = []
    
    def record(name, passed, detail=""):
        status_str = "[PASS]" if passed else "[FAIL]"
        results.append((name, passed, detail))
        print(f"{status_str} {name}: {detail}")

    # 1. FastAPI Server Health Check
    try:
        req = urllib.request.urlopen("http://127.0.0.1:8000/docs", timeout=5)
        record("Test 1: FastAPI Health & Documentation", req.getcode() == 200, f"HTTP {req.getcode()}")
    except Exception as e:
        record("Test 1: FastAPI Health & Documentation", False, f"Server unreachable: {e}")

    # 2. Database Empty State for Business Tables
    empty_tables = [
        "organizations", "companies", "employees", "transactions", "accounts",
        "products", "product_types", "job_types", "payrolls", "attendances",
        "wage_records", "job_work_entries", "daily_ledger_balances", "universal_assets",
        "universal_asset_documents", "asset_document_blobs", "asset_field_values",
        "asset_maintenance_records", "asset_maintenance_particulars", "asset_maintenance_payments",
        "record_verifications", "record_edit_delete_requests", "record_unlock_grants",
        "verification_policies", "verification_policy_verifiers", "verification_policy_history",
        "audit_logs", "audit_chain_heads"
    ]
    with database.engine.connect() as conn:
        all_empty = True
        failed_tables = []
        for t in empty_tables:
            cnt = conn.execute(text(f"SELECT COUNT(*) FROM `{t}`")).scalar()
            if cnt != 0:
                all_empty = False
                failed_tables.append(f"{t} ({cnt} rows)")
        record("Test 2: Business & Operational Tables Empty (0 records)", all_empty, 
               "All 28 operational tables empty" if all_empty else f"Non-empty tables: {', '.join(failed_tables)}")

    # 3. System Defaults Preserved
    with database.engine.connect() as conn:
        perms_cnt = conn.execute(text("SELECT COUNT(*) FROM permissions")).scalar()
        roles = conn.execute(text("SELECT id, name, code, scope FROM roles")).fetchall()
        global_cfgs = conn.execute(text("SELECT COUNT(*) FROM app_configurations")).scalar()
        asset_types = conn.execute(text("SELECT COUNT(*) FROM asset_types")).scalar()
        asset_fields = conn.execute(text("SELECT COUNT(*) FROM asset_field_definitions")).scalar()
        asset_lookups = conn.execute(text("SELECT COUNT(*) FROM asset_lookup_fields")).scalar()
        
        t3_pass = (perms_cnt in (93, 352) and len(roles) == 3 and global_cfgs == 6 and asset_types == 8)
        record("Test 3: Predefined System Metadata Preserved", t3_pass,
               f"Master Permissions: {perms_cnt}, System Roles: {len(roles)}, Global Configs: {global_cfgs}, Asset Types: {asset_types}, Fields: {asset_fields}, Lookups: {asset_lookups}")

    # 4. Root Administrator Credentials & Unbound State
    with database.engine.connect() as conn:
        admin_row = conn.execute(text("SELECT id, username, role, is_active, is_global_admin, organization_id, company_id, hashed_password FROM users")).fetchall()
        t4_pass = (len(admin_row) == 1 and admin_row[0][1] == "admin" and admin_row[0][2] == "SuperAdmin" 
                   and admin_row[0][5] is None and admin_row[0][6] is None)
        pwd_valid = auth.verify_password("admin", admin_row[0][7]) if (admin_row and admin_row[0][7]) else False
        record("Test 4: Root Admin User (Preserved & Unlinked for Onboarding)", t4_pass and pwd_valid,
               f"User: {admin_row[0][1]}, Role: {admin_row[0][2]}, Org: {admin_row[0][5]}, Comp: {admin_row[0][6]}, Password Verified: {pwd_valid}")

    # 5. Clean Authentication API Endpoint (/auth/token)
    try:
        login_data = urllib.parse.urlencode({"username": "admin", "password": "admin"}).encode("utf-8")
        req = urllib.request.Request(
            "http://127.0.0.1:8000/auth/token",
            data=login_data,
            headers={"Content-Type": "application/x-www-form-urlencoded"}
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            login_resp = json.loads(resp.read().decode("utf-8"))
            access_token = login_resp.get("access_token")
            token_type = login_resp.get("token_type")
            t5_pass = (access_token is not None and token_type == "bearer")
            record("Test 5: Administrator Login API (POST /auth/token -> JWT Bearer Issued)", t5_pass,
                   f"Token received ({len(access_token)} chars), token_type: {token_type}")
    except Exception as e:
        record("Test 5: Administrator Login API (POST /auth/token -> JWT Bearer Issued)", False, f"Login failed: {e}")

    # 6. Fresh Onboarding Simulation: Create Org -> Create Company -> Create User -> Create Employee
    db = database.SessionLocal()
    created_org_id = None
    created_comp_id = None
    created_user_id = None
    created_emp_id = None
    try:
        # Create fresh test Organization
        new_org = models.Organization(
            org_name="FRESH_INSTALL_TEST_ORG",
            code="fresh_test_org",
            phone="9999999999",
            email="test@freshssms.com"
        )
        db.add(new_org)
        db.flush()
        created_org_id = new_org.organization_id

        # Create fresh test Company
        new_comp = models.Company(
            name="FRESH_INSTALL_TEST_CO",
            code="fresh_test_co",
            organization_id=created_org_id
        )
        db.add(new_comp)
        db.flush()
        created_comp_id = new_comp.id

        # Create fresh test User
        new_user = models.User(
            username="fresh_user",
            hashed_password=auth.get_password_hash("password123"),
            role="User",
            organization_id=created_org_id,
            company_id=created_comp_id,
            is_active=True
        )
        db.add(new_user)
        db.flush()
        created_user_id = new_user.id

        # Create fresh test Employee
        new_emp = models.Employee(
            name="Fresh Test Worker",
            designation="Operator",
            company_id=created_comp_id
        )
        db.add(new_emp)
        db.flush()
        created_emp_id = new_emp.id

        db.commit()
        record("Test 6: Fresh Onboarding Creation Flow (Org -> Company -> User -> Employee)", True,
               f"Created Org ID {created_org_id}, Comp ID {created_comp_id}, User ID {created_user_id}, Emp ID {created_emp_id}")

        # 7. Verification that new entities resolve cleanly with 0 legacy baggage
        emp_list = db.query(models.Employee).filter(models.Employee.company_id == created_comp_id).all()
        t7_pass = (len(emp_list) == 1 and emp_list[0].name == "Fresh Test Worker")
        record("Test 7: Scope Isolation (No legacy records leak into new company)", t7_pass,
               f"Company {created_comp_id} has exactly {len(emp_list)} employee: '{emp_list[0].name}'")

    except Exception as e:
        db.rollback()
        record("Test 6: Fresh Onboarding Creation Flow", False, f"Failed: {e}")
        record("Test 7: Scope Isolation", False, f"Failed: {e}")
    finally:
        # Clean up test onboarding entities so production stays clean
        try:
            if created_emp_id:
                db.query(models.Employee).filter(models.Employee.id == created_emp_id).delete()
            if created_user_id:
                db.query(models.User).filter(models.User.id == created_user_id).delete()
            if created_comp_id:
                db.query(models.Company).filter(models.Company.id == created_comp_id).delete()
            if created_org_id:
                db.query(models.Organization).filter(models.Organization.organization_id == created_org_id).delete()
            db.commit()
        except Exception as ex:
            print("Cleanup notice:", ex)
        finally:
            db.close()

    # 8. Final Database State Verification
    with database.engine.connect() as conn:
        final_org_cnt = conn.execute(text("SELECT COUNT(*) FROM organizations")).scalar()
        final_comp_cnt = conn.execute(text("SELECT COUNT(*) FROM companies")).scalar()
        final_user_cnt = conn.execute(text("SELECT COUNT(*) FROM users")).scalar()
        final_emp_cnt = conn.execute(text("SELECT COUNT(*) FROM employees")).scalar()
        t8_pass = (final_org_cnt == 0 and final_comp_cnt == 0 and final_user_cnt == 1 and final_emp_cnt == 0)
        record("Test 8: Database Pristine State (0 orgs, 0 companies, 1 root admin, 0 employees)", t8_pass,
               f"Orgs: {final_org_cnt}, Companies: {final_comp_cnt}, Users: {final_user_cnt}, Employees: {final_emp_cnt}")

    total_passed = sum(1 for _, p, _ in results if p)
    print("\n=====================================================================")
    print(f"VERIFICATION SUITE COMPLETE: {total_passed}/{len(results)} PASSED")
    print("=====================================================================\n")
    return total_passed == len(results)

if __name__ == "__main__":
    success = run_verification()
    sys.exit(0 if success else 1)
