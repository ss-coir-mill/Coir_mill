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

        # Create OrgAdmin user (non-system level)
        oa_user = auth.get_user(db, "del_org_admin")
        if not oa_user:
            oa_user = models.User(
                username="del_org_admin",
                name="Del Org Admin",
                hashed_password=auth.get_password_hash("pass123"),
                role="OrgAdmin",
                is_global_admin=False,
                organization_id=999,
                company_id=None
            )
            db.add(oa_user)
            db.commit()

        db.refresh(sa_user)
        db.refresh(oa_user)
        sa_token = auth.create_access_token(data={"sub": sa_user.username})
        oa_token = auth.create_access_token(data={"sub": oa_user.username})

        yield {
            "sa_token": sa_token,
            "oa_token": oa_token,
            "org_id": 999,
            "comp_with_records": 999,
            "comp_clean": 998,
        }
    finally:
        # Cleanup
        try:
            db.query(models.Transaction).filter(models.Transaction.company_id.in_([998, 999])).delete(synchronize_session=False)
            db.query(models.User).filter(models.User.username.in_(["del_super_admin", "del_org_admin"])).delete(synchronize_session=False)
            db.query(models.Company).filter(models.Company.id.in_([998, 999])).delete(synchronize_session=False)
            db.query(models.Organisation).filter(models.Organisation.id == 999).delete(synchronize_session=False)
            db.commit()
        except Exception:
            pass
        db.close()


def test_non_super_admin_cannot_delete_company(setup_test_companies):
    oa_token = setup_test_companies["oa_token"]
    comp_id = setup_test_companies["comp_clean"]

    resp = client.delete(
        f"/companies/{comp_id}",
        headers={"Authorization": f"Bearer {oa_token}"}
    )
    assert resp.status_code == 403
    assert "Only system-level Super Admin can delete a company" in resp.json()["detail"]


def test_super_admin_cannot_delete_company_with_active_records_without_force(setup_test_companies):
    sa_token = setup_test_companies["sa_token"]
    comp_id = setup_test_companies["comp_with_records"]

    resp = client.delete(
        f"/companies/{comp_id}",
        headers={"Authorization": f"Bearer {sa_token}"}
    )
    assert resp.status_code == 400
    assert "Cannot delete company" in resp.json()["detail"]
    assert "Active records exist" in resp.json()["detail"]
    assert "financial transactions" in resp.json()["detail"]


def test_super_admin_can_force_delete_company(setup_test_companies):
    sa_token = setup_test_companies["sa_token"]
    comp_id = setup_test_companies["comp_with_records"]

    resp = client.delete(
        f"/companies/{comp_id}?force=true",
        headers={"Authorization": f"Bearer {sa_token}"}
    )
    assert resp.status_code == 200
    assert resp.json()["status"] == "success"
    assert "deleted successfully" in resp.json()["message"]
