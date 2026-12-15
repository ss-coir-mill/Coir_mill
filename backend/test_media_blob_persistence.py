import os
import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(__file__))

import auth
import database
import models
import permission_registry
from main import app
from rbac import invalidate_permissions_cache
from tenant_db_manager import get_registry_db, get_tenant_db

SCRATCH_DB = Path(__file__).parent / ".pytest_media_blob.db"
_media_engine = create_engine(
    f"sqlite:///{SCRATCH_DB.as_posix()}",
    connect_args={"check_same_thread": False},
)
_MediaSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=_media_engine)

client = TestClient(app)


def _get_media_test_db():
    db = _MediaSessionLocal()
    try:
        yield db
    finally:
        db.close()


@pytest.fixture(scope="module")
def media_env():
    prev_tenant = app.dependency_overrides.get(get_tenant_db)
    prev_reg = app.dependency_overrides.get(get_registry_db)
    prev_db = app.dependency_overrides.get(database.get_db)
    app.dependency_overrides[get_tenant_db] = _get_media_test_db
    app.dependency_overrides[get_registry_db] = _get_media_test_db
    app.dependency_overrides[database.get_db] = _get_media_test_db
    models.Base.metadata.create_all(bind=_media_engine)
    db = _MediaSessionLocal()
    try:
        permission_registry.sync_permissions(db)
        invalidate_permissions_cache()

        # Idempotently clean only our synthetic test records
        db.query(models.StoredMediaBlob).filter(
            (models.StoredMediaBlob.company_id.in_([7801, 7802]))
            | (models.StoredMediaBlob.organisation_id == 7701)
        ).delete(synchronize_session=False)
        existing_u = db.query(models.User).filter(models.User.username == "media_super").first()
        if existing_u:
            db.query(models.StoredMediaBlob).filter(models.StoredMediaBlob.user_id == existing_u.id).delete(synchronize_session=False)
            db.query(models.UserRole).filter(models.UserRole.user_id == existing_u.id).delete(synchronize_session=False)
            db.delete(existing_u)
        existing_r = db.query(models.Role).filter(models.Role.code == "MEDIA_ADMIN").first()
        if existing_r:
            db.query(models.RolePermission).filter(models.RolePermission.role_id == existing_r.id).delete(synchronize_session=False)
            db.delete(existing_r)
        db.query(models.Company).filter(models.Company.id.in_([7801, 7802])).delete(synchronize_session=False)
        db.query(models.Organization).filter(models.Organization.organization_id == 7701).delete(synchronize_session=False)
        db.commit()

        org = models.Organization(organization_id=7701, org_name="Media Org", code="MEDO", is_active=True)
        db.add(org)
        db.commit()

        c1 = models.Company(id=7801, name="Media Co 1", organization_id=7701, status="Active", is_active=True)
        c2 = models.Company(id=7802, name="Media Co 2", organization_id=7701, status="Active", is_active=True)
        db.add_all([c1, c2])
        db.commit()

        role = models.Role(
            name="Media Admin",
            code="MEDIA_ADMIN",
            scope="organisation",
            organization_id=7701,
        )
        db.add(role)
        db.commit()
        db.refresh(role)

        for p in db.query(models.Permission).all():
            db.add(models.RolePermission(role_id=role.id, permission_id=p.id))
        db.commit()

        u = models.User(
            username="media_super",
            hashed_password=auth.get_password_hash("Pass@123"),
            role="SuperAdmin",
            is_global_admin=True,
            organization_id=7701,
            company_id=7801,
            is_active=True,
            status="Active",
        )
        db.add(u)
        db.commit()
        db.refresh(u)

        db.add(models.UserRole(user_id=u.id, role_id=role.id, company_id=7801, is_active=True))
        db.add(models.UserRole(user_id=u.id, role_id=role.id, company_id=7802, is_active=True))
        db.commit()

        token = auth.create_access_token({"sub": u.username, "role": "SuperAdmin"})
        yield {
            "h1": {"Authorization": f"Bearer {token}", "X-Company-ID": "7801"},
            "h2": {"Authorization": f"Bearer {token}", "X-Company-ID": "7802"},
        }
    finally:
        if prev_tenant is not None:
            app.dependency_overrides[get_tenant_db] = prev_tenant
        else:
            app.dependency_overrides.pop(get_tenant_db, None)
        if prev_reg is not None:
            app.dependency_overrides[get_registry_db] = prev_reg
        else:
            app.dependency_overrides.pop(get_registry_db, None)
        if prev_db is not None:
            app.dependency_overrides[database.get_db] = prev_db
        else:
            app.dependency_overrides.pop(database.get_db, None)
        db.close()


def _remove_disk_file(rel_path: str):
    if os.path.isfile(rel_path):
        os.remove(rel_path)


def test_profile_picture_persists_in_db_after_disk_wipe(media_env):
    png_bytes = b"\x89PNG\r\n\x1a\navatar-persistent-binary-payload"
    res = client.post(
        "/auth/profile/picture",
        files={"file": ("my_avatar.png", png_bytes, "image/png")},
        headers=media_env["h1"],
    )
    assert res.status_code == 200, res.text
    pic_url = res.json()["profile_pic"]
    assert pic_url.startswith("/auth/profile/picture/")
    fn = os.path.basename(pic_url)

    # Simulate Render container restart wiping ephemeral uploads/ folder for this file
    _remove_disk_file(os.path.join("uploads", "avatars", fn))

    # Connected devices can still fetch from both new and legacy routes via DB BLOB
    r_new = client.get(pic_url)
    assert r_new.status_code == 200
    assert r_new.content == png_bytes

    r_legacy = client.get(f"/uploads/avatars/{fn}")
    assert r_legacy.status_code == 200
    assert r_legacy.content == png_bytes

    # Deleting removes from DB cleanly
    del_res = client.delete("/auth/profile/picture", headers=media_env["h1"])
    assert del_res.status_code == 200
    assert client.get(pic_url).status_code == 404


def test_org_and_company_logos_persist_in_db_across_devices(media_env):
    org_logo_bytes = b"\x89PNG\r\n\x1a\norg-logo-persistent"
    r_org = client.post(
        "/organisations/upload-logo",
        files={"file": ("org.png", org_logo_bytes, "image/png")},
        headers=media_env["h1"],
    )
    assert r_org.status_code == 200, r_org.text
    org_url = r_org.json()["file_url"]
    org_fn = r_org.json()["unique_name"]

    comp_logo_bytes = b"\x89PNG\r\n\x1a\ncompany-logo-persistent"
    r_comp = client.post(
        "/config/company/logo",
        files={"file": ("comp.png", comp_logo_bytes, "image/png")},
        headers=media_env["h1"],
    )
    assert r_comp.status_code == 200, r_comp.text
    comp_url = r_comp.json()["logo_filename"]
    assert comp_url.startswith("/config/company/logo/")

    # Simulate Render container restart wiping ephemeral uploads/ files
    _remove_disk_file(os.path.join("uploads", "logos", org_fn))
    _remove_disk_file(os.path.join("uploads", "company_logos", os.path.basename(comp_url)))

    assert client.get(org_url).status_code == 200
    assert client.get(org_url).content == org_logo_bytes
    assert client.get(f"/organisations/logo/{org_fn}").content == org_logo_bytes

    assert client.get(comp_url).status_code == 200
    assert client.get(comp_url).content == comp_logo_bytes

    # /config/company exposes persisted logo URL for all connected devices
    cfg = client.get("/config/company", headers=media_env["h1"]).json()
    assert cfg["logo_filename"] == comp_url


def test_documents_persist_in_db_with_company_isolation(media_env):
    pdf_bytes = b"%PDF-1.4\npersistent-company-document\n%%EOF"
    r_up = client.post(
        "/documents/upload",
        files={"file": ("bill_001.pdf", pdf_bytes, "application/pdf")},
        headers=media_env["h1"],
    )
    assert r_up.status_code == 200, r_up.text
    dl_url = r_up.json()["file_url"]

    # Delete disk file to prove DB BLOB is serving the document
    _remove_disk_file(r_up.json()["storage_path"])

    # Same company connected device downloads successfully
    r_dl = client.get(dl_url, headers=media_env["h1"])
    assert r_dl.status_code == 200
    assert r_dl.content == pdf_bytes

    # Another company cannot access company 7801's document
    r_other = client.get(dl_url, headers=media_env["h2"])
    assert r_other.status_code == 404

    # Delete removes DB BLOB
    fn = os.path.basename(dl_url)
    assert client.delete(f"/documents/{fn}", headers=media_env["h1"]).status_code == 200
    assert client.get(dl_url, headers=media_env["h1"]).status_code == 404
