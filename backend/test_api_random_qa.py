import os
import sys
import unittest
import tempfile
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.abspath("backend"))

import models, database, auth
from main import app
from random_test_data_generator import PythonRandomTestDataGenerator

class RandomApiQaTestCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Create an isolated temporary test database (Never touch production!)
        cls.temp_db_fd, cls.temp_db_path = tempfile.mkstemp(suffix=".db")
        cls.test_engine = create_engine(
            f"sqlite:///{cls.temp_db_path}",
            connect_args={"check_same_thread": False}
        )
        cls.TestSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=cls.test_engine)
        
        # Create all schema tables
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
        cls.gen = PythonRandomTestDataGenerator(seed=404)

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
        
        # Seed Company 1 (Primary Mill)
        self.company1 = self.db.query(models.Company).filter_by(name="Company 1 - SS Coir").first()
        if not self.company1:
            self.company1 = models.Company(name="Company 1 - SS Coir")
            self.db.add(self.company1)
            self.db.commit()
            self.db.refresh(self.company1)

        # Seed Company 2 (Competitor Mill)
        self.company2 = self.db.query(models.Company).filter_by(name="Company 2 - Rival Coir").first()
        if not self.company2:
            self.company2 = models.Company(name="Company 2 - Rival Coir")
            self.db.add(self.company2)
            self.db.commit()
            self.db.refresh(self.company2)

        # User 1 (Admin of Company 1 only, NOT SuperAdmin)
        self.user1 = self.db.query(models.User).filter_by(username="coir_manager_1").first()
        if not self.user1:
            self.user1 = models.User(
                username="coir_manager_1",
                hashed_password=auth.get_password_hash("millpass123"),
                company_id=self.company1.id,
                role="Manager"
            )
            self.db.add(self.user1)
            self.db.commit()
            self.db.refresh(self.user1)

        # Assign User 1 strictly to Company 1
        m1 = self.db.query(models.CompanyUser).filter_by(user_id=self.user1.id, company_id=self.company1.id).first()
        if not m1:
            self.db.add(models.CompanyUser(user_id=self.user1.id, company_id=self.company1.id, role="Manager"))
            self.db.commit()

        # Token for User 1
        self.token1 = auth.create_access_token({"sub": self.user1.username})
        self.headers_co1 = {
            "Authorization": f"Bearer {self.token1}",
            "X-Company-ID": str(self.company1.id)
        }

    def tearDown(self):
        self.db.close()

    # -------------------------------------------------------------------------
    # 6.1 Authentication & Token Security Tests
    # -------------------------------------------------------------------------
    def test_6_1_authentication_flow(self):
        # 1. Valid login
        resp = self.client.post("/auth/token", data={
            "username": "coir_manager_1",
            "password": "millpass123"
        })
        self.assertEqual(resp.status_code, 200)
        data = resp.json()
        self.assertIn("access_token", data)
        self.assertEqual(data["token_type"], "bearer")

        # 2. Invalid password
        resp_bad = self.client.post("/auth/token", data={
            "username": "coir_manager_1",
            "password": "wrong_password"
        })
        self.assertEqual(resp_bad.status_code, 401)

        # 3. Non-existent user
        resp_nouser = self.client.post("/auth/token", data={
            "username": "non_existent_user_999",
            "password": "some_password"
        })
        self.assertEqual(resp_nouser.status_code, 401)

        # 4. Access protected route with invalid token
        resp_invalid_token = self.client.get(
            "/ledger/accounts",
            headers={"Authorization": "Bearer INVALID_TOKEN_XYZ", "X-Company-ID": "1"}
        )
        self.assertEqual(resp_invalid_token.status_code, 401)

    # -------------------------------------------------------------------------
    # 6.2 Multi-Tenant Company Isolation Tests
    # -------------------------------------------------------------------------
    def test_6_2_cross_company_access_forbidden(self):
        # User 1 belongs ONLY to Company 1.
        # Attempting to access Company 2 with X-Company-ID: 2 must return 403 Forbidden.
        headers_attack = {
            "Authorization": f"Bearer {self.token1}",
            "X-Company-ID": str(self.company2.id)
        }
        resp = self.client.get("/ledger/accounts", headers=headers_attack)
        self.assertEqual(
            resp.status_code, 403,
            "User 1 must NOT be allowed to access Company 2 resources!"
        )

    def test_6_2_tenant_data_isolation(self):
        # Create an account in Company 1
        acc1 = models.Account(
            company_id=self.company1.id,
            name="Petty Cash Company 1",
            type="Cash",
            opening_balance=5000.0,
            current_balance=5000.0
        )
        # Create an account in Company 2
        acc2 = models.Account(
            company_id=self.company2.id,
            name="Secret Account Company 2",
            type="Bank",
            opening_balance=999999.0,
            current_balance=999999.0
        )
        self.db.add(acc1)
        self.db.add(acc2)
        self.db.commit()

        # Query accounts as Company 1
        resp = self.client.get("/ledger/accounts", headers=self.headers_co1)
        self.assertEqual(resp.status_code, 200)
        account_names = [a["name"] for a in resp.json()]

        self.assertIn("Petty Cash Company 1", account_names)
        self.assertNotIn(
            "Secret Account Company 2", account_names,
            "Company 1 must never see Company 2's accounts!"
        )

    # -------------------------------------------------------------------------
    # 6.3 Document Upload & Whitelist Security Tests
    # -------------------------------------------------------------------------
    def test_6_3_document_extension_whitelist(self):
        # 1. Valid PDF upload
        pdf_bytes = b"%PDF-1.4 simulated pdf invoice for testing"
        res_pdf = self.client.post(
            "/documents/upload",
            files={"file": ("invoice_sample.pdf", pdf_bytes, "application/pdf")},
            headers=self.headers_co1
        )
        self.assertEqual(res_pdf.status_code, 200)
        doc_info = res_pdf.json()
        self.assertEqual(doc_info["status"], "success")
        unique_name = doc_info["unique_name"]

        # 2. Download by authorized company
        dl_resp = self.client.get(f"/documents/download/{unique_name}", headers=self.headers_co1)
        self.assertEqual(dl_resp.status_code, 200)
        self.assertEqual(dl_resp.content, pdf_bytes)

        # 3. Blocked download by unauthorized company (Company 2)
        headers_co2 = {
            "Authorization": f"Bearer {self.token1}",
            "X-Company-ID": str(self.company2.id)
        }
        dl_co2_resp = self.client.get(f"/documents/download/{unique_name}", headers=headers_co2)
        self.assertIn(dl_co2_resp.status_code, [403, 404])

        # 4. Reject dangerous executable uploads
        bad_extensions = [
            ("malicious.exe", b"MZ...", "application/x-msdownload"),
            ("script.sh", b"#!/bin/bash rm -rf /", "application/x-sh"),
            ("batch.bat", b"@echo off", "application/x-bat"),
        ]
        for fname, content, mtype in bad_extensions:
            bad_res = self.client.post(
                "/documents/upload",
                files={"file": (fname, content, mtype)},
                headers=self.headers_co1
            )
            self.assertEqual(
                bad_res.status_code, 400,
                f"File {fname} with unsafe extension must be rejected with HTTP 400!"
            )

        # Cleanup uploaded document
        self.client.delete(f"/documents/{unique_name}", headers=self.headers_co1)

    # -------------------------------------------------------------------------
    # 6.4 Ledger Sync Idempotency Tests
    # -------------------------------------------------------------------------
    def test_6_4_ledger_sync_idempotency_random_variations(self):
        txns = [
            {
                "offline_id": f"rand_offline_txn_{self.gen.rand.randint(10000, 99999)}",
                "txn_date": self.gen.random_date_str(year=2026),
                "txn_type": "Debit",
                "module": "Purchases",
                "category": "Raw Material",
                "detail": "Procurement of Husk",
                "amount": self.gen.random_amount(1000.0, 5000.0)
            }
        ]

        # Initial Push
        resp1 = self.client.post("/ledger/transactions", json=txns, headers=self.headers_co1)
        self.assertEqual(resp1.status_code, 200)

        # Retry Push (Simulated network timeout retry)
        resp2 = self.client.post("/ledger/transactions", json=txns, headers=self.headers_co1)
        self.assertEqual(resp2.status_code, 200)

        # Verify only 1 record exists in DB for this offline_id
        db = self.TestSessionLocal()
        count = db.query(models.Transaction).filter_by(
            company_id=self.company1.id,
            offline_id=txns[0]["offline_id"]
        ).count()
        db.close()
        self.assertEqual(count, 1, "Duplicate transactions must not be created on repeated sync!")

    # -------------------------------------------------------------------------
    # 6.5 HR Attendance Zero-Hour Enforcement
    # -------------------------------------------------------------------------
    def test_6_5_hr_absent_employee_forces_zero_hours(self):
        emp = models.Employee(
            company_id=self.company1.id,
            name="K. Selvaraj",
            designation="Fibre Cleaner",
            wage_type="Daily",
            wage_rate=450.0
        )
        self.db.add(emp)
        self.db.commit()
        self.db.refresh(emp)

        # Post attendance with status="Absent" but erroneous hours_worked=8.0 and permission_hours=3.0
        res = self.client.post("/hr/attendance", json={
            "employee_id": emp.id,
            "date": "2026-10-15",
            "status": "Absent",
            "hours_worked": 8.0,
            "permission_hours": 3.0,
            "permission_reason": "Personal work"
        }, headers=self.headers_co1)

        self.assertEqual(res.status_code, 200)
        data = res.json()
        self.assertEqual(data["status"], "Absent")
        self.assertEqual(data["hours_worked"], 0.0, "Hours worked must be reset to 0.0 when status is Absent!")
        self.assertEqual(data["permission_hours"], 0.0, "Permission hours must be reset to 0.0 when status is Absent!")


if __name__ == "__main__":
    unittest.main()
