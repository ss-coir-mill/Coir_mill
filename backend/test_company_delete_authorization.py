import pytest
from fastapi.testclient import TestClient
import sys
import os
sys.path.insert(0, os.path.dirname(__file__))

from main import app
import models
import auth
import database
from datetime import datetime

client = TestClient(app)

@pytest.fixture(scope="module")
def setup_test_companies():
    db = database.SessionLocal()
    try:
        # Create Org 999
        org = db.query(models.Organisation).filter(models.Organisation.id == 999).first()
        if not org:
            org = models.Organisation(id=999, name="Delete Test Org", code="DTO999", status="Active")
            db.add(org)
            db.commit()

        # Create Company 998 and 999
        for cid in [998, 999]:
            comp = db.query(models.Company).filter(models.Company.id == cid).first()
            if not comp:
                comp = models.Company(id=cid, name=f"Delete Test Comp {cid}", organisation_id=999, status="Active")
                db.add(comp)
        db.commit()

        # Add a financial transaction to Company 999 to test dependent records check
        txn = db.query(models.Transaction).filter(models.Transaction.company_id == 999).first()
        if not txn:
            txn = models.Transaction(
                company_id=999,
                txn_type="Income",
                category="Sales",
                amount=5000.0,
                description="Test transaction for company deletion"
            )
            db.add(txn)
            db.commit()

        # Create SuperAdmin user
        sa_user = auth.get_user(db, "del_super_admin")
        if not sa_user:
            sa_user = models.User(
                username="del_super_admin",
                name="Del Super Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="SuperAdmin",
                is_global_admin=True,
                company_id=None
            )
            db.add(sa_user)
            db.commit()

        # Create non-admin staff user
        staff_user = auth.get_user(db, "del_staff_user")
        if not staff_user:
            staff_user = models.User(
                username="del_staff_user",
                name="Del Staff User",
                hashed_password=auth.get_password_hash("pass123"),
                role="Staff",
                is_global_admin=False,
                organization_id=999,
                company_id=None
            )
            db.add(staff_user)
            db.commit()

        db.refresh(sa_user)
        db.refresh(staff_user)
        sa_token = auth.create_access_token(data={"sub": sa_user.username})
        staff_token = auth.create_access_token(data={"sub": staff_user.username})

        yield {
            "sa_token": sa_token,
            "staff_token": staff_token,
            "org_id": 999,
            "comp_with_records": 999,
            "comp_clean": 998,
        }
    finally:
        # Cleanup
        try:
            db.query(models.Transaction).filter(models.Transaction.company_id.in_([998, 999])).delete(synchronize_session=False)
            db.query(models.User).filter(models.User.username.in_(["del_super_admin", "del_staff_user", "del_org_admin"])).delete(synchronize_session=False)
            db.query(models.Company).filter(models.Company.id.in_([998, 999])).delete(synchronize_session=False)
            db.query(models.Organisation).filter(models.Organisation.id == 999).delete(synchronize_session=False)
            db.commit()
        except Exception:
            pass
        db.close()


def test_non_admin_cannot_delete_company(setup_test_companies):
    staff_token = setup_test_companies["staff_token"]
    comp_id = setup_test_companies["comp_clean"]

    resp = client.delete(
        f"/companies/{comp_id}",
        headers={"Authorization": f"Bearer {staff_token}"}
    )
    assert resp.status_code == 403
    assert "Permission denied" in resp.json()["detail"]


def test_delete_company_cascades_active_records_automatically(setup_test_companies):
    sa_token = setup_test_companies["sa_token"]
    comp_id = setup_test_companies["comp_with_records"]

    resp = client.delete(
        f"/companies/{comp_id}",
        headers={"Authorization": f"Bearer {sa_token}"}
    )
    assert resp.status_code == 200
    assert resp.json()["status"] == "success"
    assert "deleted successfully" in resp.json()["message"]

    # Verify transaction and company are completely deleted
    db = database.SessionLocal()
    try:
        assert db.query(models.Transaction).filter(models.Transaction.company_id == comp_id).count() == 0
        assert db.query(models.Company).filter(models.Company.id == comp_id).count() == 0
    finally:
        db.close()


def test_delete_organisation_cascades_companies_and_records_automatically(setup_test_companies):
    sa_token = setup_test_companies["sa_token"]
    org_id = setup_test_companies["org_id"]
    clean_comp_id = setup_test_companies["comp_clean"]

    # First test: default soft-delete lifecycle
    resp = client.delete(
        f"/organisations/{org_id}",
        headers={"Authorization": f"Bearer {sa_token}"}
    )
    assert resp.status_code == 200
    assert resp.json()["status"] == "success"
    assert "deactivated successfully (soft-delete)" in resp.json()["message"]

    db = database.SessionLocal()
    try:
        org = db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
        assert org is not None
        assert org.is_active is False
    finally:
        db.close()

    # Second test: hard purge with hard_delete=True
    resp = client.delete(
        f"/organisations/{org_id}?hard_delete=true",
        headers={"Authorization": f"Bearer {sa_token}"}
    )
    assert resp.status_code == 200
    assert resp.json()["status"] == "success"
    assert "permanently deleted successfully" in resp.json()["message"]

    # Verify organisation and its companies are completely deleted
    db = database.SessionLocal()
    try:
        assert db.query(models.Company).filter(models.Company.id == clean_comp_id).count() == 0
        assert db.query(models.Organisation).filter(models.Organisation.id == org_id).count() == 0
    finally:
        db.close()
