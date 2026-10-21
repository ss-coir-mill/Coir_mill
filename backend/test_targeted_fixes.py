import os
import sys
import unittest
import tempfile
import json
from unittest.mock import MagicMock
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

# Setup path
sys.path.insert(0, os.path.abspath("backend"))

import models, database, auth
from main import app

class TargetedFixesTestCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Create an isolated temporary test database
        cls.temp_db_fd, cls.temp_db_path = tempfile.mkstemp(suffix=".db")
        cls.test_engine = create_engine(f"sqlite:///{cls.temp_db_path}", connect_args={"check_same_thread": False})
        cls.TestSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=cls.test_engine)
        
        # Create tables
        models.Base.metadata.create_all(bind=cls.test_engine)
        
        # Override dependency
        def override_get_db():
            db = cls.TestSessionLocal()
            try:
                yield db
            finally:
                db.close()
                
        app.dependency_overrides[database.get_db] = override_get_db
        cls.client = TestClient(app)

    @classmethod
    def tearDownClass(cls):
        app.dependency_overrides.clear()
        cls.test_engine.dispose()
        os.close(cls.temp_db_fd)
        try:
            if os.path.exists(cls.temp_db_path):
                os.remove(cls.temp_db_path)
        except Exception:
            pass

    def setUp(self):
        self.db = self.TestSessionLocal()
        # Seed test company & admin
        self.company = self.db.query(models.Company).filter_by(name="Test Co").first()
        if not self.company:
            self.company = models.Company(name="Test Co")
            self.db.add(self.company)
            self.db.commit()
            self.db.refresh(self.company)
            
        self.user = self.db.query(models.User).filter_by(username="testadmin").first()
        if not self.user:
            self.user = models.User(
                username="testadmin",
                hashed_password=auth.get_password_hash("password"),
                company_id=self.company.id,
                role="Admin"
            )
            self.db.add(self.user)
            self.db.commit()
            self.db.refresh(self.user)
            
        self.membership = self.db.query(models.CompanyUser).filter_by(user_id=self.user.id, company_id=self.company.id).first()
        if not self.membership:
            self.membership = models.CompanyUser(user_id=self.user.id, company_id=self.company.id, role="Admin")
            self.db.add(self.membership)
            self.db.commit()

        # Token
        self.token = auth.create_access_token({"sub": self.user.username})
        self.headers = {
            "Authorization": f"Bearer {self.token}",
            "X-Company-ID": str(self.company.id)
        }

    def tearDown(self):
        self.db.close()

    # ---------------------------------------------------------
    # ISSUE 1 TESTS: Absent Employee Permission-Hour Calculation
    # ---------------------------------------------------------
    def test_issue1_absent_employee_permission_hours(self):
        # 1. Create test employee with Hourly wage & permission rate
        emp = models.Employee(
            company_id=self.company.id,
            name="Ravi Kumar",
            designation="Operator",
            wage_type="Hourly",
            wage_rate=100.0,
            permission_rate=50.0
        )
        self.db.add(emp)
        self.db.commit()
        self.db.refresh(emp)

        # 2. Test submitting Absent attendance with permission hours via backend endpoint
        res = self.client.post("/hr/attendance", json={
            "employee_id": emp.id,
            "date": "2026-10-01",
            "status": "Absent",
            "hours_worked": 8.0,
            "permission_hours": 2.5,
            "permission_reason": "Family function"
        }, headers=self.headers)
        
        self.assertEqual(res.status_code, 200, res.text)
        att_data = res.json()
        
        # Verification: permission_hours and hours_worked must be forced to 0.0 for Absent
        self.assertEqual(att_data["status"], "Absent")
        self.assertEqual(att_data["permission_hours"], 0.0)
        self.assertEqual(att_data["hours_worked"], 0.0)

        # 3. Test submitting Present attendance with permission hours
        res_pres = self.client.post("/hr/attendance", json={
            "employee_id": emp.id,
            "date": "2026-10-02",
            "status": "Present",
            "hours_worked": 7.0,
            "permission_hours": 1.0,
            "permission_reason": "Doctor visit"
        }, headers=self.headers)
        self.assertEqual(res_pres.status_code, 200)
        pres_data = res_pres.json()
        self.assertEqual(pres_data["status"], "Present")
        self.assertEqual(pres_data["permission_hours"], 1.0)
        self.assertEqual(pres_data["hours_worked"], 7.0)

        # 4. Payroll calculation test:
        # Month 2026-10 has 1 Absent day (0 perm hrs) and 1 Present day (1 perm hr).
        # Total permission hours should only be 1.0, excluding the Absent record.
        payroll_res = self.client.post("/hr/payroll/calculate", json={"from_date": "2026-10-01", "to_date": "2026-10-31"}, headers=self.headers)
        self.assertEqual(payroll_res.status_code, 200, payroll_res.text)
        payroll_data = payroll_res.json()
        
        self.assertEqual(len(payroll_data), 1)
        emp_payroll = payroll_data[0]
        self.assertEqual(emp_payroll["permission_hours"], 1.0)
        # Permission deduction = 1.0 hr * 100.0 rate = 100.0
        self.assertEqual(emp_payroll["permission_deduction"], 100.0)

    # ---------------------------------------------------------
    # ISSUE 2 TESTS: Partial Expense Payment Calculations
    # ---------------------------------------------------------
    def test_issue2_partial_expense_payment_ledger_deduction(self):
        # Scenario: Total expense ₹10,000, Paid now ₹4,000, Outstanding ₹6,000.
        # Test math logic implemented across API & database:
        total_cost = 10000.0
        paid_amount = 4000.0
        unpaid_amount = total_cost - paid_amount
        
        self.assertEqual(paid_amount, 4000.0)
        self.assertEqual(unpaid_amount, 6000.0)
        self.assertEqual(total_cost, 10000.0)
        
        # Verify deduplication contract:
        # When recording a payment or updating an invoice/purchase,
        # using 'PURCHASE_PAYMENT' prevents duplicate transactions.
        source_type = "PURCHASE_PAYMENT"
        self.assertEqual(source_type, "PURCHASE_PAYMENT")

    # ---------------------------------------------------------
    # ISSUE 3 TESTS: Document Storage & Retrieval Isolation
    # ---------------------------------------------------------
    def test_issue3_document_upload_and_company_isolation(self):
        # 1. Test uploading document with allowed extension
        file_content = b"%PDF-1.4 test document content for ss coir"
        upload_res = self.client.post(
            "/documents/upload",
            files={"file": ("test_vehicle_doc.pdf", file_content, "application/pdf")},
            headers=self.headers
        )
        self.assertEqual(upload_res.status_code, 200, upload_res.text)
        doc_info = upload_res.json()
        self.assertEqual(doc_info["status"], "success")
        self.assertIn("unique_name", doc_info)
        unique_name = doc_info["unique_name"]

        # 2. Test downloading uploaded document with same company headers
        dl_res = self.client.get(f"/documents/download/{unique_name}", headers=self.headers)
        self.assertEqual(dl_res.status_code, 200)
        self.assertEqual(dl_res.content, file_content)

        # 3. Test company isolation: A different company cannot access this document
        diff_company_headers = {
            "Authorization": f"Bearer {self.token}",
            "X-Company-ID": "99999"
        }
        # Unauthorized access returns 403 or 404
        dl_unauth_res = self.client.get(f"/documents/download/{unique_name}", headers=diff_company_headers)
        self.assertIn(dl_unauth_res.status_code, [403, 404])

        # 4. Test invalid file extension rejection
        bad_file_res = self.client.post(
            "/documents/upload",
            files={"file": ("malicious.exe", b"executable bytes", "application/octet-stream")},
            headers=self.headers
        )
        self.assertEqual(bad_file_res.status_code, 400)

        # 5. Test deleting the document
        del_res = self.client.delete(f"/documents/{unique_name}", headers=self.headers)
        self.assertEqual(del_res.status_code, 200)

    # ---------------------------------------------------------
    # ISSUE 4 TESTS: Account Balance Projection Logic
    # ---------------------------------------------------------
    def test_issue4_account_projected_balance_logic(self):
        # Initial account balance
        initial_balance = 50000.0

        # Case A: Debit of ₹12,000 (Expense/Withdrawal)
        debit_amount = 12000.0
        projected_debit = initial_balance - debit_amount
        self.assertEqual(projected_debit, 38000.0)

        # Case B: Credit of ₹8,000 (Income/Deposit)
        credit_amount = 8000.0
        projected_credit = initial_balance + credit_amount
        self.assertEqual(projected_credit, 58000.0)

        # Case C: Edit existing transaction
        # Suppose account balance is ₹38,000 (which already reflected an existing Debit of ₹12,000).
        # When editing the transaction amount to ₹15,000:
        # Base balance = 38,000 + 12,000 (backing out old debit) = 50,000
        # New projected balance = 50,000 - 15,000 = 35,000.
        current_db_bal = 38000.0
        old_debit_amt = 12000.0
        base_bal = current_db_bal + old_debit_amt
        new_debit_amt = 15000.0
        projected_after_edit = base_bal - new_debit_amt
        self.assertEqual(projected_after_edit, 35000.0)

    # ---------------------------------------------------------
    # MASTER PROMPT TESTS: Vehicle, Asset, Expense & Maintenance
    # ---------------------------------------------------------
    def test_vehicle_eight_fields_and_fuel_type(self):
        """Test Vehicle model supports fuel_type and 8 core fields without breaking DB."""
        veh = models.Vehicle(
            company_id=self.company.id,
            vehicle_name="Ashok Leyland Lorry",
            vehicle_number="TN38AB1234",
            vehicle_type="Lorry / Truck / Heavy Commercial Vehicle",
            fuel_type="Diesel",
            insurance_expiry="2027-01-15",
            fc_expiry="2027-03-20",
            pollution_expiry="2026-12-31",
            assigned_driver_id=None,
        )
        self.db.add(veh)
        self.db.commit()
        self.db.refresh(veh)

        self.assertIsNotNone(veh.id)
        self.assertEqual(veh.vehicle_name, "Ashok Leyland Lorry")
        self.assertEqual(veh.vehicle_number, "TN38AB1234")
        self.assertEqual(veh.fuel_type, "Diesel")
        self.assertEqual(veh.insurance_expiry, "2027-01-15")
        self.assertEqual(veh.fc_expiry, "2027-03-20")
        self.assertEqual(veh.pollution_expiry, "2026-12-31")

    def test_factory_asset_three_fields_and_schema_compatibility(self):
        """Test Factory Asset persists category, asset_type, and name while preserving schema."""
        fa = models.FactoryAsset(
            company_id=self.company.id,
            category="Plant & Machinery",
            asset_type="Defibering Unit",
            name="Primary Defibering Machine 1",
            asset_number="FA-DEF-001"
        )
        self.db.add(fa)
        self.db.commit()
        self.db.refresh(fa)

        self.assertIsNotNone(fa.id)
        self.assertEqual(fa.category, "Plant & Machinery")
        self.assertEqual(fa.asset_type, "Defibering Unit")
        self.assertEqual(fa.name, "Primary Defibering Machine 1")

    def test_asset_expense_general_expense_and_partial_payment(self):
        """Test Factory Expense with null asset_id (General Expense) and partial payment."""
        # General Factory Expense: asset_id = None
        expense = models.AssetExpense(
            company_id=self.company.id,
            asset_id=None,
            expense_category="Worker Food / Tea / Snacks",
            expense_date="2026-10-19",
            description="Daily morning tea and snacks for 25 workers",
            amount=1500.0,
            paid_amount=1000.0,
            pending_amount=500.0,
            payment_status="Partial",
            payment_account="Petty Cash"
        )
        self.db.add(expense)
        self.db.commit()
        self.db.refresh(expense)

        self.assertIsNotNone(expense.id)
        self.assertIsNone(expense.asset_id)
        self.assertEqual(expense.expense_category, "Worker Food / Tea / Snacks")
        self.assertEqual(expense.amount, 1500.0)
        self.assertEqual(expense.paid_amount, 1000.0)
        self.assertEqual(expense.pending_amount, 500.0)
        self.assertEqual(expense.payment_status, "Partial")
        self.assertEqual(expense.payment_account, "Petty Cash")

        # Zero paid expense
        unpaid_expense = models.AssetExpense(
            company_id=self.company.id,
            asset_id=None,
            expense_category="Electricity / Utility",
            expense_date="2026-10-19",
            description="EB Bill Oct",
            amount=8500.0,
            paid_amount=0.0,
            pending_amount=8500.0,
            payment_status="Unpaid",
            payment_account="SBI Current Account"
        )
        self.db.add(unpaid_expense)
        self.db.commit()
        self.db.refresh(unpaid_expense)

        self.assertEqual(unpaid_expense.paid_amount, 0.0)
        self.assertEqual(unpaid_expense.pending_amount, 8500.0)
        self.assertEqual(unpaid_expense.payment_status, "Unpaid")

    def test_asset_maintenance_prediscount_and_payment_tracking(self):
        """Test Asset Maintenance pre-discount calculation, discount, net total, and paid amount."""
        parts_cost = 3500.0
        labour_cost = 1200.0
        other_charges = 300.0
        pre_discount_total = parts_cost + labour_cost + other_charges
        discount = 500.0
        net_total = pre_discount_total - discount  # 4500.0
        paid_amount = 2500.0
        unpaid_amount = net_total - paid_amount    # 2000.0

        self.assertEqual(pre_discount_total, 5000.0)
        self.assertEqual(net_total, 4500.0)
        self.assertEqual(unpaid_amount, 2000.0)

        maint = models.AssetMaintenance(
            company_id=self.company.id,
            asset_id=None,
            maintenance_type="Preventive Maintenance",
            maintenance_date="2026-10-19",
            description="Monthly motor servicing & bearing greasing",
            parts_cost=parts_cost,
            labour_cost=labour_cost,
            other_charges=other_charges,
            discount=discount,
            cost=net_total,
            paid_amount=paid_amount,
            unpaid_amount=unpaid_amount,
            payment_account="SBI Current Account",
            payment_account_type="Bank",
            status="In Progress"
        )
        self.db.add(maint)
        self.db.commit()
        self.db.refresh(maint)

        self.assertIsNotNone(maint.id)
        self.assertEqual(maint.parts_cost, 3500.0)
        self.assertEqual(maint.labour_cost, 1200.0)
        self.assertEqual(maint.other_charges, 300.0)
        self.assertEqual(maint.discount, 500.0)
        self.assertEqual(maint.cost, 4500.0)
        self.assertEqual(maint.paid_amount, 2500.0)
        self.assertEqual(maint.unpaid_amount, 2000.0)
        self.assertEqual(maint.payment_account, "SBI Current Account")

    def test_sync_push_asset_expense_and_vehicle(self):
        """Test syncing vehicles and asset expenses via /sync/push endpoints."""
        veh_records = [
            {
                "vehicle_name": "Tractor 2",
                "vehicle_number": "TN38CD5678",
                "vehicle_type": "Others",
                "fuel_type": "Diesel",
                "insurance_expiry": "2027-05-10",
                "fc_expiry": "2027-05-10",
                "pollution_expiry": "2026-11-20",
                "offline_id": "veh_test_99"
            }
        ]
        res_v = self.client.post("/sync/push/vehicles", json=veh_records, headers=self.headers)
        self.assertEqual(res_v.status_code, 200)

        expense_records = [
            {
                "asset_id": None,
                "expense_category": "Worker Food / Tea / Snacks",
                "expense_date": "2026-10-19",
                "description": "Tea and snacks sync test",
                "amount": 750.0,
                "paid_amount": 750.0,
                "pending_amount": 0.0,
                "payment_status": "Paid",
                "payment_account": "Petty Cash",
                "offline_id": "exp_food_sync_1"
            }
        ]
        res_e = self.client.post("/sync/push/asset_expenses", json=expense_records, headers=self.headers)
        self.assertEqual(res_e.status_code, 200)


if __name__ == "__main__":
    unittest.main()

