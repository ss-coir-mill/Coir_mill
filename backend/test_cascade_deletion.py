import os
import sys
import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, os.path.dirname(__file__))

from main import app
import models
import auth
import database
from datetime import datetime

client = TestClient(app)

@pytest.fixture(scope="module")
def cascade_test_env():
    db = database.SessionLocal()
    org_id = 8888
    comp_id = 8888
    
    try:
        # Initial cleanup safety
        from sqlalchemy import text
        for tbl in ['invoice_items', 'invoices', 'clients', 'products', 'product_types',
                    'transactions', 'accounts', 'vehicle_maintenance_particulars',
                    'vehicle_maintenance_records', 'vehicles', 'payrolls', 'attendances',
                    'employees', 'app_configurations']:
            try:
                db.execute(text(f"DELETE FROM {tbl} WHERE company_id IN (8888, 8889)"))
            except Exception:
                pass
        try:
            db.execute(text("DELETE FROM companies WHERE id IN (8888, 8889) OR organisation_id = 8888"))
            db.execute(text("DELETE FROM organizations WHERE organization_id = 8888"))
            db.execute(text("DELETE FROM organisations WHERE id = 8888"))
            db.execute(text("DELETE FROM users WHERE username = 'cascade_test_admin'"))
            db.commit()
        except Exception:
            pass

        # Create SuperAdmin
        admin_user = auth.get_user(db, "cascade_test_admin")
        if not admin_user:
            admin_user = models.User(
                username="cascade_test_admin",
                name="Cascade Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="SuperAdmin",
                is_global_admin=True,
                company_id=None
            )
            db.add(admin_user)
            db.commit()

        admin_token = auth.create_access_token(data={"sub": admin_user.username})

        # Create Org
        org = db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
        if not org:
            org = models.Organisation(id=org_id, name="Cascade Test Org", code="CTO8888", status="Active")
            db.add(org)
            db.commit()

        # Create Company
        comp = db.query(models.Company).filter(models.Company.id == comp_id).first()
        if not comp:
            comp = models.Company(id=comp_id, name="Cascade Test Comp", organisation_id=org_id, status="Active")
            db.add(comp)
            db.commit()

        # Seed records across multiple domains:
        # 1. Employee
        emp = models.Employee(
            company_id=comp_id,
            name="Cascade Worker",
            designation="Tester",
            phone="9876543210",
            wage_type="Daily",
            wage_rate=450.0
        )
        db.add(emp)
        db.commit()

        # 2. Attendance & Wage & Payroll
        att = models.Attendance(
            company_id=comp_id,
            employee_id=emp.id,
            date=datetime.utcnow(),
            status="Present"
        )
        db.add(att)

        pay = models.Payroll(
            company_id=comp_id,
            employee_id=emp.id,
            from_date="2026-10-01",
            to_date="2026-10-31",
            wage_type="Daily",
            wage_rate=450.0,
            net_salary=10800.0,
            status="Paid"
        )
        db.add(pay)

        # 3. Vehicle & Maintenance
        veh = models.Vehicle(
            company_id=comp_id,
            vehicle_number="TN88-TEST-8888",
            vehicle_type="Truck"
        )
        db.add(veh)
        db.commit()

        vmr = models.VehicleMaintenanceRecord(
            company_id=comp_id,
            vehicle_id=veh.id,
            maintenance_date="2026-10-29",
            total_amount=1500.0
        )
        db.add(vmr)
        db.commit()

        vmp = models.VehicleMaintenanceParticular(
            company_id=comp_id,
            maintenance_id=vmr.id,
            description="Oil Change",
            amount=1500.0
        )
        db.add(vmp)

        # 4. Account & Transaction
        acc = models.Account(
            company_id=comp_id,
            name="Test Cash Account",
            type="Cash",
            current_balance=50000.0
        )
        db.add(acc)

        txn = models.Transaction(
            company_id=comp_id,
            txn_type="Income",
            category="Sales",
            amount=2000.0,
            description="Cascade test txn"
        )
        db.add(txn)

        # 5. Product & ProductType
        pt = models.ProductType(
            company_id=comp_id,
            name="Cascade Product Type"
        )
        db.add(pt)
        db.commit()

        prod = models.Product(
            company_id=comp_id,
            type_id=pt.id,
            name="Cascade Finished Goods",
            default_selling_price=250.0
        )
        db.add(prod)

        # 6. Client & Invoice
        client_rec = models.Client(
            company_id=comp_id,
            company_name="Cascade Client",
            phone="9123456789"
        )
        db.add(client_rec)
        db.commit()

        inv = models.Invoice(
            company_id=comp_id,
            client_id=client_rec.id,
            total_amount=500.0
        )
        db.add(inv)
        db.commit()

        inv_item = models.InvoiceItem(
            company_id=comp_id,
            invoice_id=inv.id,
            product_id=prod.id,
            quantity=2.0,
            price_per_unit=250.0,
            amount=500.0
        )
        db.add(inv_item)

        # 7. AppConfiguration
        app_cfg = models.AppConfiguration(
            company_id=comp_id,
            organisation_id=org_id,
            category="TestCategory",
            name="CascadeConfigVal"
        )
        db.add(app_cfg)
        db.commit()

        yield {
            "token": admin_token,
            "org_id": org_id,
            "comp_id": comp_id,
            "emp_id": emp.id,
            "veh_id": veh.id,
            "vmr_id": vmr.id,
            "acc_id": acc.id,
            "prod_id": prod.id,
            "inv_id": inv.id
        }

    finally:
        # Final cleanup safety net
        try:
            from sqlalchemy import text
            for tbl in ['invoice_items', 'invoices', 'clients', 'products', 'product_types',
                        'transactions', 'accounts', 'vehicle_maintenance_particulars',
                        'vehicle_maintenance_records', 'vehicles', 'payrolls', 'attendances',
                        'employees', 'app_configurations']:
                try:
                    db.execute(text(f"DELETE FROM {tbl} WHERE company_id IN (8888, 8889)"))
                except Exception:
                    pass
            db.execute(text("DELETE FROM companies WHERE id IN (8888, 8889) OR organisation_id = 8888"))
            db.execute(text("DELETE FROM organizations WHERE organization_id = 8888"))
            db.execute(text("DELETE FROM organisations WHERE id = 8888"))
            db.execute(text("DELETE FROM users WHERE username = 'cascade_test_admin'"))
            db.commit()
        except Exception:
            pass
        db.close()


def test_cascade_delete_company_deletes_all_related_records(cascade_test_env):
    token = cascade_test_env["token"]
    comp_id = cascade_test_env["comp_id"]
    headers = {"Authorization": f"Bearer {token}"}

    # Delete company - must automatically cascade all records without error
    resp = client.delete(f"/companies/{comp_id}", headers=headers)
    assert resp.status_code == 200
    assert resp.json()["status"] == "success"
    assert "deleted successfully" in resp.json()["message"]

    db = database.SessionLocal()
    try:
        # Company deleted
        assert db.query(models.Company).filter(models.Company.id == comp_id).count() == 0

        # HR & Attendance deleted
        assert db.query(models.Employee).filter(models.Employee.company_id == comp_id).count() == 0
        assert db.query(models.Attendance).filter(models.Attendance.company_id == comp_id).count() == 0
        assert db.query(models.Payroll).filter(models.Payroll.company_id == comp_id).count() == 0

        # Vehicles & Maintenance deleted
        assert db.query(models.Vehicle).filter(models.Vehicle.company_id == comp_id).count() == 0
        assert db.query(models.VehicleMaintenanceRecord).filter(models.VehicleMaintenanceRecord.company_id == comp_id).count() == 0
        assert db.query(models.VehicleMaintenanceParticular).filter(models.VehicleMaintenanceParticular.company_id == comp_id).count() == 0

        # Ledger & Accounts deleted
        assert db.query(models.Account).filter(models.Account.company_id == comp_id).count() == 0
        assert db.query(models.Transaction).filter(models.Transaction.company_id == comp_id).count() == 0

        # Products & Inventory deleted
        assert db.query(models.Product).filter(models.Product.company_id == comp_id).count() == 0
        assert db.query(models.ProductType).filter(models.ProductType.company_id == comp_id).count() == 0

        # Invoices & Items deleted
        assert db.query(models.Invoice).filter(models.Invoice.company_id == comp_id).count() == 0
        assert db.query(models.InvoiceItem).filter(models.InvoiceItem.company_id == comp_id).count() == 0
        assert db.query(models.Client).filter(models.Client.company_id == comp_id).count() == 0

        # Configurations deleted
        assert db.query(models.AppConfiguration).filter(models.AppConfiguration.company_id == comp_id).count() == 0
    finally:
        db.close()


def test_cascade_delete_organisation_deletes_all_companies_and_records(cascade_test_env):
    token = cascade_test_env["token"]
    org_id = cascade_test_env["org_id"]
    headers = {"Authorization": f"Bearer {token}"}

    # Add a new company and record to test organization-level cascade
    db = database.SessionLocal()
    new_comp_id = 8889
    try:
        new_comp = models.Company(id=new_comp_id, name="Cascade Test Comp 2", organisation_id=org_id, status="Active")
        db.add(new_comp)
        db.commit()

        emp2 = models.Employee(
            company_id=new_comp_id,
            name="Org Cascade Worker",
            designation="Operator",
            phone="9111111111",
            wage_type="Daily",
            wage_rate=500.0
        )
        db.add(emp2)
        db.commit()
    finally:
        db.close()

    # Delete organisation - must automatically cascade all companies and their child records
    resp = client.delete(f"/organisations/{org_id}", headers=headers)
    assert resp.status_code == 200
    assert resp.json()["status"] == "success"
    assert "deleted successfully" in resp.json()["message"]

    db = database.SessionLocal()
    try:
        # Organization deleted
        assert db.query(models.Organisation).filter(models.Organisation.id == org_id).count() == 0
        # Dependent company deleted
        assert db.query(models.Company).filter(models.Company.id == new_comp_id).count() == 0
        # Company's employee deleted
        assert db.query(models.Employee).filter(models.Employee.company_id == new_comp_id).count() == 0
    finally:
        db.close()
