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


def test_global_format_appearance_priority_sync_and_inheritance(db_session):
    """
    System SuperAdmin updating /global-format-settings must:
    - Reject non-system admins (403)
    - Store expanded Data, Currency & Appearance preferences
    - Propagate automatically to ALL existing organisations
    - Override conflicting org-level updates while global_enforced is True
    - Automatically be inherited by newly created organisations
    - Appear in /auth/me (global_format_settings and organisations list)
    """
    uid = uuid.uuid4().hex[:6]
    org_a = models.Organization(org_name=f"OrgA {uid}", code=f"ORGA{uid}".upper(), is_active=True)
    org_b = models.Organization(org_name=f"OrgB {uid}", code=f"ORGB{uid}".upper(), is_active=True, date_format="MM/dd/yyyy", currency_symbol="$", currency_code="USD")
    db_session.add_all([org_a, org_b])
    db_session.commit()
    db_session.refresh(org_a)
    db_session.refresh(org_b)

    sa_headers = _superadmin_headers(db_session)
    org_admin = models.User(
        username=f"org_adm_g_{uid}",
        hashed_password="x",
        role="OrgAdmin",
        organization_id=org_a.organization_id,
        is_global_admin=False,
        status="Active",
        is_active=True,
    )
    db_session.add(org_admin)
    db_session.commit()
    db_session.refresh(org_admin)
    org_headers = {"Authorization": f"Bearer {auth.create_access_token(data={'sub': org_admin.username})}"}

    created_org_c_id = None
    existing_global = db_session.query(models.AppConfiguration).filter(
        models.AppConfiguration.scope == "global",
        models.AppConfiguration.category == "GLOBAL_FORMAT_APPEARANCE",
    ).all()
    snapshot_global = [(r.status, r.extra_data) for r in existing_global]

    try:
        # 1. OrgAdmin cannot update global settings
        denied = client.put(
            "/global-format-settings",
            json={"date_format": "yyyy-MM-dd", "currency_symbol": "€", "currency_code": "EUR"},
            headers=org_headers,
        )
        assert denied.status_code == 403

        # 2. SuperAdmin saves expanded Global Data, Currency & Appearance settings
        prefs_payload = {
            "time_format": "24h",
            "currency_position": "after",
            "number_format": "international",
            "decimal_precision": 3,
            "thousand_separator": ",",
            "negative_number_format": "(1,000)",
            "weight_unit": "ton",
            "quantity_unit": "Bags",
            "quantity_decimal_precision": 1,
            "font_family": "Poppins",
            "font_size": "Large",
            "font_weight": "Semi-Bold",
            "font_style": "Italic",
            "primary_color": "#0F766E",
            "background_color": "#FFFBEB",
            "sidebar_width": 300,
            "table_density": "Compact",
            "theme_mode": "Dark Mode",
            "high_contrast_mode": True,
            "tooltip_enabled": False,
            "reduced_motion": True,
            "larger_text_mode": True,
        }
        g_upd = client.put(
            "/global-format-settings",
            json={
                "date_format": "dd-MM-yyyy",
                "currency_symbol": "€",
                "currency_code": "EUR",
                "preferences": prefs_payload,
            },
            headers=sa_headers,
        )
        assert g_upd.status_code == 200, g_upd.text
        g_body = g_upd.json()
        assert g_body["global_enforced"] is True
        assert g_body["date_format"] == "dd-MM-yyyy"
        assert g_body["currency_symbol"] == "€"
        assert g_body["preferences"]["font_family"] == "Poppins"
        assert g_body["preferences"]["theme_mode"] == "Dark Mode"
        assert g_body["preferences"]["sidebar_width"] == 300

        # 3. Both existing organizations received the global settings
        for oid in (org_a.organization_id, org_b.organization_id):
            ores = client.get(f"/organisations/{oid}/format-settings", headers=sa_headers)
            assert ores.status_code == 200, ores.text
            oj = ores.json()
            assert oj["global_enforced"] is True
            assert oj["date_format"] == "dd-MM-yyyy"
            assert oj["currency_symbol"] == "€"
            assert oj["preferences"]["time_format"] == "24h"
            assert oj["preferences"]["font_family"] == "Poppins"

        # 4. OrgAdmin cannot overwrite global-enforced settings at org level
        org_try = client.put(
            f"/organisations/{org_a.organization_id}/format-settings",
            json={"date_format": "MM/dd/yyyy", "currency_symbol": "$", "currency_code": "USD"},
            headers=org_headers,
        )
        assert org_try.status_code == 403

        # 5. /auth/me delivers global_format_settings to org users
        me_res = client.get("/auth/me", headers=org_headers)
        assert me_res.status_code == 200, me_res.text
        me_json = me_res.json()
        assert me_json["global_format_settings"]["global_enforced"] is True
        assert me_json["global_format_settings"]["date_format"] == "dd-MM-yyyy"
        assert me_json["global_format_settings"]["preferences"]["high_contrast_mode"] is True

        # 6. Newly created organisation automatically inherits global settings
        c_res = client.post(
            "/organisations",
            json={"name": f"OrgC {uid}", "code": f"ORGC{uid}".upper(), "founder_name": "F3"},
            headers=sa_headers,
        )
        assert c_res.status_code in (200, 201), c_res.text
        c_body = c_res.json()
        created_org_c_id = c_body["id"]
        assert c_body["date_format"] == "dd-MM-yyyy"
        assert c_body["currency_symbol"] == "€"
        assert c_body["global_format_enforced"] is True
        assert c_body["format_preferences"]["font_family"] == "Poppins"

        # 7. Global Reset to Default propagates across orgs
        rst = client.put("/global-format-settings", json={"reset_to_default": True}, headers=sa_headers)
        assert rst.status_code == 200, rst.text
        assert rst.json()["date_format"] == "dd/MM/yyyy"
        assert rst.json()["currency_symbol"] == "₹"
        assert rst.json()["preferences"]["theme_mode"] == "Light Mode"
    finally:
        if snapshot_global:
            rows = db_session.query(models.AppConfiguration).filter(
                models.AppConfiguration.scope == "global",
                models.AppConfiguration.category == "GLOBAL_FORMAT_APPEARANCE",
            ).all()
            for idx, r in enumerate(rows):
                if idx < len(snapshot_global):
                    r.status, r.extra_data = snapshot_global[idx]
        else:
            db_session.query(models.AppConfiguration).filter(
                models.AppConfiguration.scope == "global",
                models.AppConfiguration.category == "GLOBAL_FORMAT_APPEARANCE",
            ).delete(synchronize_session=False)
        db_session.query(models.User).filter(models.User.id == org_admin.id).delete(synchronize_session=False)
        org_ids = [org_a.organization_id, org_b.organization_id] + ([created_org_c_id] if created_org_c_id else [])
        db_session.query(models.Organization).filter(models.Organization.organization_id.in_(org_ids)).delete(synchronize_session=False)
        db_session.commit()


def test_updated_role_permission_tree_sync_and_orgadmin_get_roles(db_session):
    """Verify recent permissions (Employee Reports, Advance Delete, Purchase Invoices, Format & Appearance)
    sync cleanly and OrgAdmin GET /roles works without NameError."""
    res = permission_registry.sync_permissions(db_session)
    assert res["active_total"] >= 147

    expected_new_codes = {
        "hr.employees.reports.view",
        "hr.advances.delete",
        "purchases.vendors.delete",
        "purchases.invoices.view",
        "purchases.invoices.create",
        "purchases.invoices.edit",
        "purchases.invoices.delete",
        "sales.customers.delete",
        "settings.preferences.view",
        "settings.preferences.manage",
        "settings.global_preferences.manage",
    }
    db_codes = {
        p.permission_code
        for p in db_session.query(models.Permission)
        .filter(models.Permission.is_active == True)
        .all()
    }
    assert expected_new_codes.issubset(db_codes), f"Missing: {expected_new_codes - db_codes}"

    val = permission_registry.validate_permissions(db_session)
    assert val["is_valid"] is True
    assert len(val["duplicates"]) == 0

    uid = uuid.uuid4().hex[:6]
    org = models.Organization(org_name=f"RoleListOrg_{uid}", code=f"RLO_{uid}".upper(), is_active=True)
    db_session.add(org)
    db_session.commit()
    db_session.refresh(org)

    comp = models.Company(name=f"RoleListCo_{uid}", organization_id=org.organization_id, status="Active", is_active=True)
    db_session.add(comp)
    db_session.commit()
    db_session.refresh(comp)

    org_role = models.Role(
        name=f"OrgMgr_{uid}",
        code=f"ORG_MGR_{uid}".upper(),
        scope="organisation",
        organization_id=org.organization_id,
        is_system_role=False,
        is_active=True,
        status="Active",
    )
    comp_role = models.Role(
        name=f"CompStaff_{uid}",
        code=f"COMP_STAFF_{uid}".upper(),
        scope="company",
        organization_id=org.organization_id,
        is_system_role=False,
        is_active=True,
        status="Active",
    )
    db_session.add_all([org_role, comp_role])
    db_session.commit()
    db_session.refresh(org_role)
    db_session.refresh(comp_role)

    perm_map = {
        p.permission_code: p.id
        for p in db_session.query(models.Permission).all()
    }
    for code in ("settings.roles.view", "settings.roles.manage", "settings.preferences.view", "settings.preferences.manage", "hr.employees.reports.view"):
        db_session.add(models.RolePermission(role_id=org_role.id, permission_id=perm_map[code]))

    org_admin = models.User(
        username=f"org_list_admin_{uid}",
        hashed_password="x",
        role="OrgAdmin",
        is_global_admin=False,
        organization_id=org.organization_id,
        company_id=comp.id,
        is_active=True,
        status="Active",
    )
    db_session.add(org_admin)
    db_session.commit()
    db_session.refresh(org_admin)
    db_session.add(
        models.UserRole(
            user_id=org_admin.id,
            role_id=org_role.id,
            organization_id=org.organization_id,
            company_id=comp.id,
            is_active=True,
            status="Active",
        )
    )
    db_session.commit()

    try:
        headers = {"Authorization": f"Bearer {auth.create_access_token({'sub': org_admin.username})}"}
        # Previously crashed with NameError: name 'and_' is not defined in GET /roles
        r_list = client.get("/roles", headers=headers)
        assert r_list.status_code == 200, r_list.text
        returned_ids = {r["id"] for r in r_list.json()}
        assert comp_role.id in returned_ids

        # Update company role permissions using new permission IDs
        upd = client.put(
            f"/roles/{comp_role.id}/permissions",
            json={
                "permission_ids": [
                    perm_map["settings.preferences.view"],
                    perm_map["hr.employees.reports.view"],
                ]
            },
            headers=headers,
        )
        assert upd.status_code == 200, upd.text
        assert upd.json()["permission_count"] == 2
    finally:
        db_session.query(models.UserRole).filter(models.UserRole.user_id == org_admin.id).delete(synchronize_session=False)
        db_session.query(models.RolePermission).filter(models.RolePermission.role_id.in_([org_role.id, comp_role.id])).delete(synchronize_session=False)
        db_session.query(models.User).filter(models.User.id == org_admin.id).delete(synchronize_session=False)
        db_session.query(models.Role).filter(models.Role.id.in_([org_role.id, comp_role.id])).delete(synchronize_session=False)
        db_session.query(models.Company).filter(models.Company.id == comp.id).delete(synchronize_session=False)
        db_session.query(models.Organization).filter(models.Organization.organization_id == org.organization_id).delete(synchronize_session=False)
        db_session.commit()
