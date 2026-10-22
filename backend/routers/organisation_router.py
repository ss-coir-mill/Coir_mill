import os
import datetime
from typing import List, Optional
from fastapi import APIRouter, Depends, HTTPException, status, Body
from sqlalchemy import text
from sqlalchemy.orm import Session
import models
import auth
import registry_schemas as schemas
from tenant_db_manager import get_registry_db, TenantDatabaseManager
from provisioning_service import DatabaseProvisioningService
from rbac import RBACService
from audit_service import AuditService

router = APIRouter(prefix="", tags=["organisations & companies"])

# =========================================================================
# User Context & Accessible Entities
# =========================================================================

@router.get("/auth/me", response_model=schemas.UserProfileOut)
def get_current_user_profile(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Returns current user profile, authorized organisations, and accessible companies
    with effective roles and permissions.
    """
    # 1. Retrieve user's organisations
    org_memberships = reg_db.query(models.OrganisationUser).filter(
        models.OrganisationUser.user_id == current_user.id
    ).all()
    org_ids = [m.organisation_id for m in org_memberships]
    organisations = reg_db.query(models.Organisation).filter(
        models.Organisation.id.in_(org_ids)
    ).all() if org_ids else []

    # 2. Retrieve accessible companies
    company_details: List[schemas.CompanyDetailOut] = []
    seen_comp_ids = set()
    
    # Check direct user company assignment
    target_comp_id = current_user.company_id or 1
    comp = reg_db.query(models.Company).filter(models.Company.id == target_comp_id).first()
    if comp:
        seen_comp_ids.add(comp.id)
        perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, comp.id))
        company_details.append(schemas.CompanyDetailOut(
            id=comp.id,
            organisation_id=comp.organisation_id,
            name=comp.name,
            code=comp.code,
            db_name=comp.db_name,
            status=comp.status,
            schema_version=comp.schema_version,
            provisioning_error=comp.provisioning_error,
            created_at=comp.created_at,
            updated_at=comp.updated_at,
            role=current_user.role,
            permissions=perms
        ))

    # If Admin / SuperAdmin, include all companies
    if current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin"):
        all_comps = reg_db.query(models.Company).filter(
            ~models.Company.id.in_(seen_comp_ids) if seen_comp_ids else True
        ).all()
        for c in all_comps:
            seen_comp_ids.add(c.id)
            perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, c.id))
            company_details.append(schemas.CompanyDetailOut(
                id=c.id,
                organisation_id=c.organisation_id,
                name=c.name,
                code=c.code,
                db_name=c.db_name,
                status=c.status,
                schema_version=c.schema_version,
                provisioning_error=c.provisioning_error,
                created_at=c.created_at,
                updated_at=c.updated_at,
                role=current_user.role,
                permissions=perms
            ))

    # Direct company memberships from CompanyUser (compatibility)
    direct_comps = reg_db.query(models.CompanyUser, models.Company).join(
        models.Company, models.CompanyUser.company_id == models.Company.id
    ).filter(
        models.CompanyUser.user_id == current_user.id
    ).all()

    for cu, comp in direct_comps:
        if comp.id not in seen_comp_ids:
            seen_comp_ids.add(comp.id)
            perms = list(RBACService.get_user_effective_permissions(reg_db, current_user.id, comp.id))
            cd = schemas.CompanyDetailOut(
                id=comp.id,
                organisation_id=comp.organisation_id,
                name=comp.name,
                code=comp.code,
                db_name=comp.db_name,
                status=comp.status,
                schema_version=comp.schema_version,
                provisioning_error=comp.provisioning_error,
                created_at=comp.created_at,
                updated_at=comp.updated_at,
                role=cu.role,
                permissions=perms
            )
            company_details.append(cd)


    return schemas.UserProfileOut(
        id=current_user.id,
        username=current_user.username,
        designation=current_user.designation,
        phone=current_user.phone,
        role=current_user.role,
        is_global_admin=bool(current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner")),
        organisations=[schemas.OrganisationOut.from_orm(o) for o in organisations],
        companies=company_details
    )


# =========================================================================
# Organisation Management
# =========================================================================

@router.get("/organisations", response_model=List[schemas.OrganisationOut])
def list_organisations(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner"):
        return reg_db.query(models.Organisation).all()
    
    org_ids = [
        m.organisation_id for m in reg_db.query(models.OrganisationUser).filter(
            models.OrganisationUser.user_id == current_user.id
        ).all()
    ]
    return reg_db.query(models.Organisation).filter(models.Organisation.id.in_(org_ids)).all()


@router.post("/organisations", response_model=schemas.OrganisationOut, status_code=status.HTTP_201_CREATED)
def create_organisation(
    org_in: schemas.OrganisationCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    existing = reg_db.query(models.Organisation).filter(
        (models.Organisation.name == org_in.name) | (models.Organisation.code == org_in.code)
    ).first()
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Organisation with this name or code already exists."
        )

    now = datetime.datetime.now(datetime.timezone.utc)
    org = models.Organisation(
        name=org_in.name,
        code=org_in.code,
        founder_name=org_in.founder_name,
        logo_filename=org_in.logo_filename,
        description=org_in.description,
        phone=org_in.phone,
        email=org_in.email,
        address=org_in.address,
        status="Active",
        created_at=now,
        updated_at=now
    )
    reg_db.add(org)
    reg_db.commit()
    reg_db.refresh(org)

    # Assign creator as OrgAdmin
    membership = models.OrganisationUser(
        organisation_id=org.id,
        user_id=current_user.id,
        role="OrgAdmin",
        role_id=2,
        created_at=now
    )
    reg_db.add(membership)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="CREATE_ORGANISATION",
        entity_type="organisation",
        entity_id=str(org.id),
        organisation_id=org.id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": org.name, "code": org.code, "founder_name": org.founder_name}
    )

    return org


@router.get("/organisations/{org_id}", response_model=schemas.OrganisationOut)
def get_organisation(
    org_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")
    return org


@router.put("/organisations/{org_id}", response_model=schemas.OrganisationOut)
def update_organisation(
    org_id: int,
    data: schemas.OrganisationUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")
    
    if data.name is not None:
        org.name = data.name.strip()
    if data.code is not None:
        org.code = data.code.strip()
    if data.founder_name is not None:
        org.founder_name = data.founder_name.strip() if data.founder_name else None
    if data.logo_filename is not None:
        org.logo_filename = data.logo_filename
    if data.description is not None:
        org.description = data.description.strip() if data.description else None
    if data.phone is not None:
        org.phone = data.phone.strip() if data.phone else None
    if data.email is not None:
        org.email = data.email.strip() if data.email else None
    if data.address is not None:
        org.address = data.address.strip() if data.address else None
    if data.status is not None:
        org.status = data.status

    org.updated_at = datetime.datetime.now(datetime.timezone.utc)
    reg_db.commit()
    reg_db.refresh(org)

    AuditService.log(
        db=reg_db,
        action="UPDATE_ORGANISATION",
        entity_type="organisation",
        entity_id=str(org.id),
        organisation_id=org.id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": org.name, "status": org.status, "founder_name": org.founder_name}
    )
    return org


@router.delete("/organisations/{org_id}")
def delete_organisation(
    org_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Deletes an organisation after enforcing Admin role and dependency checks."""
    if not (current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner")):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only Admins can delete an organisation."
        )

    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")

    # Check for dependent companies
    company_count = reg_db.query(models.Company).filter(models.Company.organisation_id == org_id).count()
    if company_count > 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot delete organisation '{org.name}'. There are {company_count} company(ies) linked to it. Please reassign or delete companies first."
        )

    # Clean up memberships
    reg_db.query(models.OrganisationUser).filter(models.OrganisationUser.organisation_id == org_id).delete(synchronize_session=False)

    org_name = org.name
    reg_db.delete(org)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="DELETE_ORGANISATION",
        entity_type="organisation",
        entity_id=str(org_id),
        organisation_id=org_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": org_name}
    )

    return {"status": "success", "message": f"Organisation '{org_name}' deleted successfully."}


@router.patch("/organisations/{org_id}/status")
def set_organisation_status(
    org_id: int,
    status_val: str = Body(..., embed=True),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    org = reg_db.query(models.Organisation).filter(models.Organisation.id == org_id).first()
    if not org:
        raise HTTPException(status_code=404, detail="Organisation not found.")
    
    org.status = status_val
    org.updated_at = datetime.datetime.now(datetime.timezone.utc)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="SET_ORGANISATION_STATUS",
        entity_type="organisation",
        entity_id=str(org.id),
        organisation_id=org.id,
        user_id=current_user.id,
        username=current_user.username,
        details={"status": status_val}
    )
    return {"status": "success", "organisation_id": org.id, "new_status": status_val}


# =========================================================================
# Company Management & Automated Provisioning
# =========================================================================

@router.get("/organisations/{org_id}/companies", response_model=List[schemas.CompanyOut])
def list_companies_in_organisation(
    org_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    # Verify membership in Organisation
    is_org_admin = reg_db.query(models.OrganisationUser).filter(
        models.OrganisationUser.organisation_id == org_id,
        models.OrganisationUser.user_id == current_user.id,
        models.OrganisationUser.role == "OrgAdmin"
    ).first()

    if is_org_admin or current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner"):
        return reg_db.query(models.Company).filter(models.Company.organisation_id == org_id).all()

    # Regular user: filter only companies where user has direct membership
    return reg_db.query(models.Company).join(
        models.CompanyUser, models.CompanyUser.company_id == models.Company.id
    ).filter(
        models.Company.organisation_id == org_id,
        models.CompanyUser.user_id == current_user.id
    ).all()


@router.post("/organisations/{org_id}/companies", response_model=schemas.CompanyOut, status_code=status.HTTP_201_CREATED)
def create_and_provision_company(
    org_id: int,
    comp_in: schemas.CompanyCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """
    Creates a new company record in Provisioning state and executes the
    12-step automated provisioning workflow.
    """
    # Verify OrgAdmin privilege
    is_org_admin = reg_db.query(models.OrganisationUser).filter(
        models.OrganisationUser.organisation_id == org_id,
        models.OrganisationUser.user_id == current_user.id,
        models.OrganisationUser.role == "OrgAdmin"
    ).first()

    if not is_org_admin and not current_user.is_global_admin and current_user.role not in ("SuperAdmin", "Admin", "Owner"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Organisation Administrators can provision new companies."
        )

    # Validate uniqueness
    existing = reg_db.query(models.Company).filter(models.Company.name == comp_in.name).first()
    if existing:
        raise HTTPException(status_code=400, detail=f"Company with name '{comp_in.name}' already exists.")

    code = comp_in.code or comp_in.name.lower().replace(" ", "_")
    safe_db_name = DatabaseProvisioningService.sanitize_database_name(f"comp_{code}")

    now = datetime.datetime.now(datetime.timezone.utc)
    new_company = models.Company(
        organisation_id=org_id,
        name=comp_in.name,
        code=code,
        address=comp_in.address,
        phone=comp_in.phone,
        gst=comp_in.gst,
        email=comp_in.email,
        owner=comp_in.owner,
        logo_filename=comp_in.logo_filename,
        db_name=safe_db_name,
        db_host=comp_in.db_host,
        db_port=comp_in.db_port or 3306,
        db_user=comp_in.db_user,
        db_password_encrypted=comp_in.db_password,
        status="Provisioning",
        schema_version="1.0.0",
        created_at=now,
        updated_at=now
    )
    reg_db.add(new_company)
    reg_db.commit()
    reg_db.refresh(new_company)

    # Assign creating user as CompanyAdmin (Role ID 3)
    cu = models.CompanyUser(
        company_id=new_company.id,
        user_id=current_user.id,
        role="CompanyAdmin",
        role_id=3,
        created_at=now
    )
    reg_db.add(cu)
    reg_db.commit()

    # Trigger automated provisioning
    success, msg = DatabaseProvisioningService.provision_company(
        registry_db=reg_db,
        company_id=new_company.id,
        admin_user_id=current_user.id
    )

    reg_db.refresh(new_company)

    AuditService.log(
        db=reg_db,
        action="CREATE_COMPANY",
        entity_type="company",
        entity_id=str(new_company.id),
        company_id=new_company.id,
        organisation_id=org_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": new_company.name, "code": new_company.code, "status": new_company.status}
    )

    return new_company


@router.get("/companies/{company_id}", response_model=schemas.CompanyOut)
def get_company_details(
    company_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")
    return comp


@router.put("/companies/{company_id}", response_model=schemas.CompanyOut)
def update_company(
    company_id: int,
    data: schemas.CompanyUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")
    
    if data.name is not None:
        comp.name = data.name.strip()
    if data.code is not None:
        comp.code = data.code.strip()
    if data.organisation_id is not None:
        comp.organisation_id = data.organisation_id
    if data.address is not None:
        comp.address = data.address.strip() if data.address else None
    if data.phone is not None:
        comp.phone = data.phone.strip() if data.phone else None
    if data.gst is not None:
        comp.gst = data.gst.strip() if data.gst else None
    if data.email is not None:
        comp.email = data.email.strip() if data.email else None
    if data.owner is not None:
        comp.owner = data.owner.strip() if data.owner else None
    if data.logo_filename is not None:
        comp.logo_filename = data.logo_filename
    if data.status is not None:
        comp.status = data.status

    comp.updated_at = datetime.datetime.now(datetime.timezone.utc)
    reg_db.commit()
    reg_db.refresh(comp)

    AuditService.log(
        db=reg_db,
        action="UPDATE_COMPANY",
        entity_type="company",
        entity_id=str(comp.id),
        company_id=comp.id,
        organisation_id=comp.organisation_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": comp.name, "status": comp.status}
    )
    return comp


@router.delete("/companies/{company_id}")
def delete_company(
    company_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Deletes a company with role authorization and strict financial dependency checks."""
    if not (current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner")):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Permission denied: Only Admins can delete a company."
        )

    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")

    # Strict check against business, financial, inventory, and HR records
    reasons = []
    if reg_db.query(models.Transaction.id).filter(models.Transaction.company_id == company_id).first():
        reasons.append("financial transactions")
    if reg_db.query(models.Invoice.id).filter(models.Invoice.company_id == company_id).first():
        reasons.append("sales invoices")
    if reg_db.query(models.GstInvoice.id).filter(models.GstInvoice.company_id == company_id).first():
        reasons.append("GST invoices")
    if reg_db.query(models.RawMaterialPurchase.id).filter(models.RawMaterialPurchase.company_id == company_id).first():
        reasons.append("raw material purchases")
    if reg_db.query(models.Employee.id).filter(models.Employee.company_id == company_id).first():
        reasons.append("employees")
    if reg_db.query(models.Payroll.id).filter(models.Payroll.company_id == company_id).first():
        reasons.append("payrolls")
    if reg_db.query(models.Vehicle.id).filter(models.Vehicle.company_id == company_id).first():
        reasons.append("vehicles")
    if reg_db.query(models.Asset.id).filter(models.Asset.company_id == company_id).first():
        reasons.append("assets")
    if reg_db.query(models.User.id).filter(models.User.company_id == company_id).first():
        reasons.append("assigned credentials/users")

    if reasons:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cannot delete company '{comp.name}'. Active records exist ({', '.join(reasons)}). To preserve business data, please deactivate or archive the company instead."
        )

    # Clean up memberships and company-scoped configuration tables
    reg_db.query(models.CompanyUser).filter(models.CompanyUser.company_id == company_id).delete(synchronize_session=False)
    reg_db.query(models.UserCompanyPermission).filter(models.UserCompanyPermission.company_id == company_id).delete(synchronize_session=False)
    reg_db.query(models.Role).filter(models.Role.company_id == company_id).delete(synchronize_session=False)

    for tbl in [
        'company_profile', 'accounts', 'app_configurations', 'product_types',
        'expense_types', 'job_types', 'unit_configs', 'spare_part_categories',
        'ratio_configs', 'expense_cost_fields', 'expense_cost_items', 'audit_logs'
    ]:
        try:
            reg_db.execute(text(f"DELETE FROM `{tbl}` WHERE company_id = :cid"), {"cid": company_id})
        except Exception:
            pass

    comp_name = comp.name
    comp_org_id = comp.organisation_id
    reg_db.delete(comp)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="DELETE_COMPANY",
        entity_type="company",
        entity_id=str(company_id),
        company_id=company_id,
        organisation_id=comp_org_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"name": comp_name}
    )

    return {"status": "success", "message": f"Company '{comp_name}' deleted successfully."}


@router.patch("/companies/{company_id}/status")
def set_company_status(
    company_id: int,
    status_val: str = Body(..., embed=True),
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    comp = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not comp:
        raise HTTPException(status_code=404, detail="Company not found.")
    
    comp.status = status_val
    comp.updated_at = datetime.datetime.now(datetime.timezone.utc)
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="SET_COMPANY_STATUS",
        entity_type="company",
        entity_id=str(comp.id),
        company_id=comp.id,
        organisation_id=comp.organisation_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"status": status_val}
    )
    return {"status": "success", "company_id": comp.id, "new_status": status_val}


@router.post("/companies/{company_id}/retry-provision", response_model=schemas.CompanyOut)
def retry_company_provisioning(
    company_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Retries a failed provisioning attempt idempotently."""
    company = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not company:
        raise HTTPException(status_code=404, detail="Company not found.")

    success, msg = DatabaseProvisioningService.provision_company(
        registry_db=reg_db,
        company_id=company.id,
        admin_user_id=current_user.id
    )
    reg_db.refresh(company)

    AuditService.log(
        db=reg_db,
        action="RETRY_PROVISION_COMPANY",
        entity_type="company",
        entity_id=str(company.id),
        company_id=company.id,
        organisation_id=company.organisation_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"success": success, "message": msg}
    )

    return company


@router.get("/companies/{company_id}/status")
def get_company_status(
    company_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    company = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not company:
        raise HTTPException(status_code=404, detail="Company not found.")
    
    return {
        "id": company.id,
        "name": company.name,
        "status": company.status,
        "db_name": company.db_name,
        "schema_version": company.schema_version,
        "provisioning_error": company.provisioning_error,
        "updated_at": company.updated_at
    }


# =========================================================================
# Company User & Permissions Management
# =========================================================================

@router.get("/companies/{company_id}/users", response_model=List[schemas.CompanyUserOut])
def get_company_users(
    company_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    user_map = {}
    
    # 1. Direct User table records
    users = reg_db.query(models.User).filter(
        (models.User.company_id == company_id) | (models.User.is_global_admin == True)
    ).all()
    for u in users:
        user_map[u.id] = schemas.CompanyUserOut(
            id=u.id,
            company_id=u.company_id or company_id,
            user_id=u.id,
            username=u.username,
            role=u.role,
            role_id=1,
            created_at=u.created_at
        )

    # 2. CompanyUser legacy mappings (backward compatibility)
    cu_records = reg_db.query(models.CompanyUser, models.User).join(
        models.User, models.CompanyUser.user_id == models.User.id
    ).filter(models.CompanyUser.company_id == company_id).all()
    for cu, u in cu_records:
        user_map[u.id] = schemas.CompanyUserOut(
            id=cu.id,
            company_id=cu.company_id,
            user_id=cu.user_id,
            username=u.username,
            role=cu.role,
            role_id=cu.role_id,
            created_at=cu.created_at
        )

    return list(user_map.values())


@router.post("/companies/{company_id}/users", response_model=schemas.CompanyUserOut)
def assign_user_to_company(
    company_id: int,
    data: schemas.CompanyUserCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    # Resolve role_id and role name
    role_id = data.role_id
    role_name = data.role

    if role_id is not None:
        r = reg_db.query(models.Role).filter(models.Role.id == role_id).first()
        if r:
            role_name = r.name
        else:
            role_name = "User"
    elif role_name is not None:
        r = reg_db.query(models.Role).filter(models.Role.name == role_name).first()
        if r:
            role_id = r.id
        else:
            role_id = 12
    else:
        role_id = 12
        role_name = "User"

    # Update User model directly
    u = reg_db.query(models.User).filter(models.User.id == data.user_id).first()
    if u:
        u.company_id = company_id
        if role_name:
            u.role = role_name

    existing = reg_db.query(models.CompanyUser).filter(
        models.CompanyUser.company_id == company_id,
        models.CompanyUser.user_id == data.user_id
    ).first()
    
    if existing:
        existing.role = role_name
        existing.role_id = role_id
        reg_db.commit()
        reg_db.refresh(existing)
        
        AuditService.log(
            db=reg_db,
            action="UPDATE_COMPANY_USER_ROLE",
            entity_type="company_user",
            entity_id=str(existing.id),
            company_id=company_id,
            user_id=current_user.id,
            username=current_user.username,
            details={"assigned_user_id": data.user_id, "role": role_name, "role_id": role_id}
        )

        return schemas.CompanyUserOut(
            id=existing.id,
            company_id=existing.company_id,
            user_id=existing.user_id,
            username=u.username if u else None,
            role=existing.role,
            role_id=existing.role_id,
            created_at=existing.created_at
        )

    now = datetime.datetime.now(datetime.timezone.utc)
    new_cu = models.CompanyUser(
        company_id=company_id,
        user_id=data.user_id,
        role=role_name,
        role_id=role_id,
        created_at=now
    )
    reg_db.add(new_cu)
    reg_db.commit()
    reg_db.refresh(new_cu)

    AuditService.log(
        db=reg_db,
        action="ASSIGN_USER_TO_COMPANY",
        entity_type="company_user",
        entity_id=str(new_cu.id),
        company_id=company_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"assigned_user_id": data.user_id, "role": role_name, "role_id": role_id}
    )

    return schemas.CompanyUserOut(
        id=new_cu.id,
        company_id=new_cu.company_id,
        user_id=new_cu.user_id,
        username=u.username if u else None,
        role=new_cu.role,
        role_id=new_cu.role_id,
        created_at=new_cu.created_at
    )


@router.delete("/companies/{company_id}/users/{user_id}")
def remove_user_from_company(
    company_id: int,
    user_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    # Update User model directly
    u = reg_db.query(models.User).filter(models.User.id == user_id).first()
    if u and u.company_id == company_id:
        u.company_id = None

    cu = reg_db.query(models.CompanyUser).filter(
        models.CompanyUser.company_id == company_id,
        models.CompanyUser.user_id == user_id
    ).first()
    if cu:
        reg_db.delete(cu)
    reg_db.commit()


    AuditService.log(
        db=reg_db,
        action="REVOKE_COMPANY_USER_ASSIGNMENT",
        entity_type="company_user",
        entity_id=str(user_id),
        company_id=company_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"revoked_user_id": user_id}
    )

    return {"status": "success", "message": "User removed from company."}


@router.get("/permissions", response_model=List[schemas.PermissionOut])
def list_system_permissions(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    return reg_db.query(models.Permission).all()


@router.put("/companies/{company_id}/users/{user_id}/permissions")
def update_user_company_permissions(
    company_id: int,
    user_id: int,
    update_data: schemas.UserCompanyPermissionOverridesUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Saves granular user-specific permission overrides for a company."""
    for item in update_data.overrides:
        existing = reg_db.query(models.UserCompanyPermission).filter(
            models.UserCompanyPermission.company_id == company_id,
            models.UserCompanyPermission.user_id == user_id,
            models.UserCompanyPermission.permission_id == item.permission_id
        ).first()

        if existing:
            existing.is_granted = item.is_granted
        else:
            new_ucp = models.UserCompanyPermission(
                company_id=company_id,
                user_id=user_id,
                permission_id=item.permission_id,
                is_granted=item.is_granted
            )
            reg_db.add(new_ucp)

    reg_db.commit()
    effective = list(RBACService.get_user_effective_permissions(reg_db, user_id, company_id))

    AuditService.log(
        db=reg_db,
        action="OVERRIDE_USER_COMPANY_PERMISSIONS",
        entity_type="user_company_permissions",
        entity_id=f"{company_id}_{user_id}",
        company_id=company_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"target_user_id": user_id, "overrides_count": len(update_data.overrides)}
    )

    return {"status": "success", "effective_permissions": effective}
