import os
import sys
import uuid
import pytest
from fastapi.testclient import TestClient

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from main import app
from database import SessionLocal, engine, SQLALCHEMY_DATABASE_URL
import models
import auth
import permission_registry

client = TestClient(app)


@pytest.fixture(scope="module", autouse=True)
def _bootstrap_sqlite_if_needed():
    if SQLALCHEMY_DATABASE_URL.startswith("sqlite"):
        models.Base.metadata.create_all(bind=engine)
        db = SessionLocal()
        try:
            permission_registry.sync_permissions(db)
            auth.setup_default_admin(db)
            sa = db.query(models.User).filter(models.User.role == "SuperAdmin").first()
            if not sa:
                sa = models.User(
                    username="test_superadmin",
                    hashed_password="x",
                    role="SuperAdmin",
                    is_global_admin=True,
                    is_active=True,
                    status="Active",
                )
                db.add(sa)
                db.commit()
            sys_role = db.query(models.Role).filter(models.Role.code == "SUPER_ADMIN").first()
            if not sys_role:
                sys_role = models.Role(
                    id=1,
                    name="SuperAdmin",
                    code="SUPER_ADMIN",
                    scope="system",
                    is_system_role=True,
                    is_active=True,
                    status="Active",
                )
                db.add(sys_role)
                db.commit()
        finally:
            db.close()


@pytest.fixture(scope="function")
def db_session():
    db = SessionLocal()
    try:
        yield db
    finally:
        try:
            db.close()
        except Exception:
            pass


def _superadmin_headers(db):
    admin = db.query(models.User).filter(
        (models.User.role == "SuperAdmin") | (models.User.is_global_admin == True)
    ).first()
    assert admin is not None, "SuperAdmin must exist"
    token = auth.create_access_token(data={"sub": admin.username})
    return {"Authorization": f"Bearer {token}"}


def test_superadmin_can_update_orgadmin_even_with_is_system_role_true(db_session):
    """SuperAdmin must be allowed to update org-level roles even if is_system_role=True,
    while system-scope SuperAdmin (id=1) remains strictly immutable."""
    headers = _superadmin_headers(db_session)
    suffix = uuid.uuid4().hex[:6]
    org = models.Organization(org_name=f"RoleFixOrg_{suffix}", code=f"RFO_{suffix}", is_active=True)
    db_session.add(org)
    db_session.commit()
    db_session.refresh(org)

    org_role = models.Role(
        name=f"OrgAdminTest_{suffix}",
        code=f"ORG_ADMIN_TEST_{suffix}",
        scope="organisation",
        organization_id=org.organization_id,
        is_system_role=True,
        status="Active",
        is_active=True,
    )
    db_session.add(org_role)
    db_session.commit()
    db_session.refresh(org_role)

    perms = db_session.query(models.Permission).filter(models.Permission.is_active == True).limit(5).all()
    assert len(perms) >= 2
    target_perm_ids = [perms[0].id, perms[1].id]

    try:
        res = client.put(
            f"/roles/{org_role.id}/permissions",
            json={"permission_ids": target_perm_ids},
            headers=headers,
        )
        assert res.status_code == 200, res.text
        updated_ids = {rp.permission_id for rp in db_session.query(models.RolePermission).filter(models.RolePermission.role_id == org_role.id).all()}
        assert updated_ids == set(target_perm_ids)

        # Immutable system SuperAdmin (id=1) must remain blocked (403)
        sys_role = db_session.query(models.Role).filter(models.Role.id == 1).first()
        if sys_role:
            res_sys = client.put(
                f"/roles/{sys_role.id}/permissions",
                json={"permission_ids": target_perm_ids},
                headers=headers,
            )
            assert res_sys.status_code == 403
    finally:
        db_session.query(models.RolePermission).filter(models.RolePermission.role_id == org_role.id).delete()
        db_session.query(models.Role).filter(models.Role.id == org_role.id).delete()
        db_session.query(models.Organization).filter(models.Organization.organization_id == org.organization_id).delete()
        db_session.commit()


def test_org_admin_preserves_non_delegable_existing_child_perms_and_blocks_escalation(db_session):
    """OrgAdmin editing a child role preserves pre-existing child permissions the OrgAdmin
    doesn't personally hold, while still returning 403 for newly added unowned permissions."""
    suffix = uuid.uuid4().hex[:6]
    org = models.Organization(org_name=f"OrgEsc_{suffix}", code=f"OES_{suffix}", is_active=True)
    db_session.add(org)
    db_session.commit()
    db_session.refresh(org)

    perms = db_session.query(models.Permission).filter(
        models.Permission.is_active == True,
        models.Permission.scope != "system",
    ).limit(10).all()
    if len(perms) < 4:
        perms = db_session.query(models.Permission).filter(models.Permission.is_active == True).limit(10).all()
    assert len(perms) >= 4

    # Need role_permissions.manage or roles.permissions permission on OrgAdmin so they pass endpoint RBAC
    manage_perm = db_session.query(models.Permission).filter(
        models.Permission.permission_code.in_(["roles.permissions", "config.roles.manage", "settings.roles.manage"])
    ).first()
    base_perm = perms[0]
    existing_only_perm = perms[1]  # Held by child role, NOT held by OrgAdmin
    forbidden_new_perm = perms[2]  # Held by NEITHER OrgAdmin nor child role
    for candidate in perms[3:]:
        if candidate.id not in {base_perm.id, existing_only_perm.id, manage_perm.id if manage_perm else -1}:
            forbidden_new_perm = candidate
            break

    org_role = models.Role(
        name=f"OwnerSub_{suffix}",
        code=f"OWNER_SUB_{suffix}",
        scope="organisation",
        organization_id=org.organization_id,
        status="Active",
        is_active=True,
    )
    child_role = models.Role(
        name=f"ChildAdmin_{suffix}",
        code=f"CHILD_ADM_{suffix}",
        scope="company",
        organization_id=org.organization_id,
        status="Active",
        is_active=True,
    )
    db_session.add_all([org_role, child_role])
    db_session.commit()
    db_session.refresh(org_role)
    db_session.refresh(child_role)

    db_session.add(models.RolePermission(role_id=org_role.id, permission_id=base_perm.id, role_name=org_role.name))
    if manage_perm and manage_perm.id != base_perm.id:
        db_session.add(models.RolePermission(role_id=org_role.id, permission_id=manage_perm.id, role_name=org_role.name))
    db_session.add(models.RolePermission(role_id=child_role.id, permission_id=existing_only_perm.id, role_name=child_role.name))

    org_user = models.User(
        username=f"org_owner_{suffix}",
        hashed_password="x",
        role="OrgAdmin",
        organization_id=org.organization_id,
        is_global_admin=False,
        is_active=True,
        status="Active",
    )
    db_session.add(org_user)
    db_session.commit()
    db_session.refresh(org_user)

    ur = models.UserRole(
        user_id=org_user.id,
        role_id=org_role.id,
        organization_id=org.organization_id,
        company_id=None,
        status="Active",
        is_active=True,
    )
    db_session.add(ur)
    db_session.commit()

    headers = {"Authorization": f"Bearer {auth.create_access_token(data={'sub': org_user.username})}"}

    try:
        # 1. Keeping pre-existing non-delegable perm + adding own grantable base_perm MUST succeed
        res_ok = client.put(
            f"/roles/{child_role.id}/permissions",
            json={"permission_ids": [base_perm.id, existing_only_perm.id]},
            headers=headers,
        )
        assert res_ok.status_code == 200, res_ok.text
        saved_ids = {rp.permission_id for rp in db_session.query(models.RolePermission).filter(models.RolePermission.role_id == child_role.id).all()}
        assert saved_ids == {base_perm.id, existing_only_perm.id}

        # 2. Attempting to grant unowned forbidden_new_perm MUST return 403
        res_esc = client.put(
            f"/roles/{child_role.id}/permissions",
            json={"permission_ids": [base_perm.id, forbidden_new_perm.id]},
            headers=headers,
        )
        assert res_esc.status_code == 403, res_esc.text
    finally:
        db_session.query(models.UserRole).filter(models.UserRole.user_id == org_user.id).delete()
        db_session.query(models.RolePermission).filter(models.RolePermission.role_id.in_([org_role.id, child_role.id])).delete(synchronize_session=False)
        db_session.query(models.User).filter(models.User.id == org_user.id).delete()
        db_session.query(models.Role).filter(models.Role.id.in_([org_role.id, child_role.id])).delete(synchronize_session=False)
        db_session.query(models.Organization).filter(models.Organization.organization_id == org.organization_id).delete()
        db_session.commit()


def test_org_format_settings_crud_validation_and_auth_me(db_session):
    """Organization Date Format and Currency Format settings persist per organization,
    validate inputs, enforce permissions, and appear in /auth/me."""
    sa_headers = _superadmin_headers(db_session)
    suffix = uuid.uuid4().hex[:6]
    org = models.Organization(org_name=f"FmtOrg_{suffix}", code=f"FMO_{suffix}", is_active=True)
    db_session.add(org)
    db_session.commit()
    db_session.refresh(org)

    comp = models.Company(name=f"FmtComp_{suffix}", code=f"FMC_{suffix}", organization_id=org.organization_id, is_active=True, status="Active")
    db_session.add(comp)
    db_session.commit()
    db_session.refresh(comp)

    staff_role = models.Role(
        name=f"FmtStaff_{suffix}",
        code=f"FMT_STAFF_{suffix}",
        scope="company",
        organization_id=org.organization_id,
        status="Active",
        is_active=True,
    )
    db_session.add(staff_role)
    db_session.commit()
    db_session.refresh(staff_role)

    staff_user = models.User(
        username=f"fmt_staff_{suffix}",
        hashed_password="x",
        role="Staff",
        company_id=comp.id,
        organization_id=org.organization_id,
        is_global_admin=False,
        is_active=True,
        status="Active",
    )
    org_user = models.User(
        username=f"fmt_org_{suffix}",
        hashed_password="x",
        role="OrgAdmin",
        organization_id=org.organization_id,
        is_global_admin=False,
        is_active=True,
        status="Active",
    )
    db_session.add_all([staff_user, org_user])
    db_session.commit()
    db_session.refresh(staff_user)
    db_session.refresh(org_user)

    ur_staff = models.UserRole(user_id=staff_user.id, role_id=staff_role.id, company_id=comp.id, organization_id=org.organization_id, status="Active", is_active=True)
    org_role = models.Role(
        name=f"FmtOrgAdm_{suffix}",
        code=f"FMT_OA_{suffix}",
        scope="organisation",
        organization_id=org.organization_id,
        status="Active",
        is_active=True,
    )
    db_session.add(org_role)
    db_session.commit()
    db_session.refresh(org_role)
    ur_org = models.UserRole(user_id=org_user.id, role_id=org_role.id, organization_id=org.organization_id, company_id=None, status="Active", is_active=True)
    db_session.add_all([ur_staff, ur_org])
    db_session.commit()

    staff_headers = {"Authorization": f"Bearer {auth.create_access_token(data={'sub': staff_user.username})}"}
    org_headers = {"Authorization": f"Bearer {auth.create_access_token(data={'sub': org_user.username})}"}

    try:
        # 1. Defaults via GET
        get_res = client.get(f"/organisations/{org.organization_id}/format-settings", headers=sa_headers)
        assert get_res.status_code == 200, get_res.text
        assert get_res.json()["date_format"] == "dd/MM/yyyy"
        assert get_res.json()["currency_symbol"] == "₹"

        # 2. Regular non-admin staff cannot update org format settings (403)
        denied = client.put(
            f"/organisations/{org.organization_id}/format-settings",
            json={"date_format": "yyyy-MM-dd", "currency_symbol": "$", "currency_code": "USD"},
            headers=staff_headers,
        )
        assert denied.status_code == 403

        # 3. Invalid date format is rejected cleanly (400)
        bad_fmt = client.put(
            f"/organisations/{org.organization_id}/format-settings",
            json={"date_format": "BAD/FMT", "currency_symbol": "$", "currency_code": "USD"},
            headers=sa_headers,
        )
        assert bad_fmt.status_code == 400

        # 4. SuperAdmin updates to yyyy-MM-dd + $ (USD)
        upd = client.put(
            f"/organisations/{org.organization_id}/format-settings",
            json={"date_format": "yyyy-MM-dd", "currency_symbol": "$", "currency_code": "USD"},
            headers=sa_headers,
        )
        assert upd.status_code == 200, upd.text
        assert upd.json()["date_format"] == "yyyy-MM-dd"
        assert upd.json()["currency_symbol"] == "$"
        assert upd.json()["currency_code"] == "USD"

        # 5. Alias /organizations/{org_id}/format-settings returns updated settings for OrgAdmin
        alias_get = client.get(f"/organizations/{org.organization_id}/format-settings", headers=org_headers)
        assert alias_get.status_code == 200, alias_get.text
        assert alias_get.json()["date_format"] == "yyyy-MM-dd"
        assert alias_get.json()["currency_symbol"] == "$"

        # 6. /auth/me includes organization format settings
        me_res = client.get("/auth/me", headers=org_headers)
        assert me_res.status_code == 200, me_res.text
        orgs = me_res.json().get("organisations", [])
        matching = [o for o in orgs if o.get("id") == org.organization_id]
        assert len(matching) == 1
        assert matching[0]["date_format"] == "yyyy-MM-dd"
        assert matching[0]["currency_symbol"] == "$"
        assert matching[0]["currency_code"] == "USD"
    finally:
        db_session.query(models.UserRole).filter(models.UserRole.user_id.in_([staff_user.id, org_user.id])).delete(synchronize_session=False)
        db_session.query(models.User).filter(models.User.id.in_([staff_user.id, org_user.id])).delete(synchronize_session=False)
        db_session.query(models.Role).filter(models.Role.id.in_([staff_role.id, org_role.id])).delete(synchronize_session=False)
        db_session.query(models.Company).filter(models.Company.id == comp.id).delete()
        db_session.query(models.Organization).filter(models.Organization.organization_id == org.organization_id).delete()
        db_session.commit()
