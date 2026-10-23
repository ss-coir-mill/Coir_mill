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
    if current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner"):
        organisations = reg_db.query(models.Organisation).all()
    else:
        user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first() if current_user.company_id else None
        if user_comp and user_comp.organisation_id:
            organisations = reg_db.query(models.Organisation).filter(models.Organisation.id == user_comp.organisation_id).all()
        else:
            organisations = []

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
@router.get("/organizations", response_model=List[schemas.OrganisationOut])
def list_organisations(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if current_user.is_global_admin or current_user.role in ("SuperAdmin", "Admin", "Owner"):
        return reg_db.query(models.Organisation).all()
    
    user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first() if current_user.company_id else None
    if user_comp and user_comp.organisation_id:
        return reg_db.query(models.Organisation).filter(models.Organisation.id == user_comp.organisation_id).all()
    return []


@router.post("/organisations", response_model=schemas.OrganisationOut, status_code=status.HTTP_201_CREATED)
@router.post("/organizations", response_model=schemas.OrganisationOut, status_code=status.HTTP_201_CREATED)
def create_organisation(
    org_in: schemas.OrganisationCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    import re, time
    clean_code = org_in.code or re.sub(r'[^A-Z0-9]', '', org_in.name.upper())[:20] or f"ORG_{int(time.time())}"
    existing = reg_db.query(models.Organisation).filter(
        (models.Organisation.name == org_in.name) | (models.Organisation.code == clean_code)
    ).first()
    if existing:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Organisation with this name or code already exists."
        )

    now = datetime.datetime.now(datetime.timezone.utc)
    org = models.Organisation(
        name=org_in.name,
        code=clean_code,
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

    # Sync to organizations table
    try:
        new_org = models.Organization(
            organization_id=org.id,
            org_name=org.name,
            code=org.code,
            founder_name=org.founder_name,
            logo_filename=org.logo_filename,
            description=org.description,
            phone=org.phone,
            email=org.email,
            address=org.address,
            is_active=True,
            created_at=now,
            updated_at=now
        )
        reg_db.add(new_org)
        reg_db.commit()
    except Exception as e:
        print(f"[OrganisationRouter] Sync to organizations table: {e}")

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
@router.get("/organizations/{org_id}", response_model=schemas.OrganisationOut)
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
@router.put("/organizations/{org_id}", response_model=schemas.OrganisationOut)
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

    # Sync to organizations table
    try:
        norm_org = reg_db.query(models.Organization).filter(models.Organization.organization_id == org_id).first()
        if norm_org:
            norm_org.org_name = org.name
            norm_org.code = org.code
            norm_org.founder_name = org.founder_name
            norm_org.logo_filename = org.logo_filename
            norm_org.description = org.description
            norm_org.phone = org.phone
            norm_org.email = org.email
            norm_org.address = org.address
            norm_org.is_active = (org.status == "Active")
            norm_org.updated_at = org.updated_at
            reg_db.commit()
    except Exception as e:
        print(f"[OrganisationRouter] Sync update to organizations table: {e}")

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
@router.delete("/organizations/{org_id}")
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

    org_name = org.name
    reg_db.delete(org)
    try:
        norm_org = reg_db.query(models.Organization).filter(models.Organization.organization_id == org_id).first()
        if norm_org:
            reg_db.delete(norm_org)
    except Exception as e:
        print(f"[OrganisationRouter] Sync delete to organizations table: {e}")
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
@router.patch("/organizations/{org_id}/status")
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
    try:
        norm_org = reg_db.query(models.Organization).filter(models.Organization.organization_id == org_id).first()
        if norm_org:
            norm_org.is_active = (status_val == "Active")
            norm_org.updated_at = org.updated_at
    except Exception as e:
        print(f"[OrganisationRouter] Sync status to organizations table: {e}")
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
@router.get("/organizations/{org_id}/companies", response_model=List[schemas.CompanyOut])
def list_companies_in_organisation(
    org_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    if current_user.is_global_admin or current_user.role == "SuperAdmin":
        return reg_db.query(models.Company).filter(models.Company.organisation_id == org_id).all()

    # For users who are not global SuperAdmins, verify they belong to the requested organisation
    user_org_id = None
    if current_user.company_id:
        user_comp = reg_db.query(models.Company).filter(models.Company.id == current_user.company_id).first()
        if user_comp:
            user_org_id = user_comp.organisation_id

    if user_org_id and user_org_id != org_id:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Access denied: Cannot access companies outside your authorized organisation."
        )

    if current_user.role in ("Admin", "Owner", "OrgAdmin"):
        return reg_db.query(models.Company).filter(models.Company.organisation_id == org_id).all()

    # Regular user: filter only companies where user has direct membership
    return reg_db.query(models.Company).filter(
        models.Company.organisation_id == org_id,
        models.Company.id == current_user.company_id
    ).all()


@router.post("/organisations/{org_id}/companies", response_model=schemas.CompanyOut, status_code=status.HTTP_201_CREATED)
@router.post("/organizations/{org_id}/companies", response_model=schemas.CompanyOut, status_code=status.HTTP_201_CREATED)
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
    if not current_user.is_global_admin and current_user.role not in ("SuperAdmin", "Admin", "Owner", "OrgAdmin"):
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Only Administrators can provision new companies."
        )

    # Validate uniqueness
    clean_name = comp_in.name.strip()
    existing = reg_db.query(models.Company).filter(
        models.Company.name == clean_name
    ).first()

    if existing:
        is_same_org = (existing.organisation_id == org_id or existing.organization_id == org_id)
        is_recent = False
        if existing.created_at:
            try:
                created_utc = existing.created_at.replace(tzinfo=datetime.timezone.utc) if existing.created_at.tzinfo is None else existing.created_at
                is_recent = (datetime.datetime.now(datetime.timezone.utc) - created_utc).total_seconds() < 300
            except Exception:
                pass

        # If it belongs to this organisation and is incomplete, failed, or was created within the last 5 minutes:
        if is_same_org and (existing.status in ("Provisioning", "Provisioning-Failed") or is_recent):
            success, msg = DatabaseProvisioningService.provision_company(
                registry_db=reg_db,
                company_id=existing.id,
                admin_user_id=current_user.id
            )
            existing.status = "Active"
            existing.provisioning_error = None
            reg_db.commit()
            reg_db.refresh(existing)
            return existing
        else:
            raise HTTPException(status_code=400, detail=f"Company with name '{clean_name}' already exists.")

    base_code = (comp_in.code or comp_in.name.lower().replace(" ", "_")).strip().upper()
    code = base_code
    code_match = reg_db.query(models.Company).filter(models.Company.code == code).first()
    if code_match:
        import time
        code = f"{base_code}_{int(time.time()) % 10000}"

    target_db_name = comp_in.db_name or os.getenv("DB_NAME", "u528000132_ssms_db")

    now = datetime.datetime.now(datetime.timezone.utc)
    new_company = models.Company(
        organisation_id=org_id,
        organization_id=org_id,
        name=clean_name,
        company_name=clean_name,
        code=code,
        address=comp_in.address,
        phone=comp_in.phone,
        gst=comp_in.gst,
        email=comp_in.email,
        owner=comp_in.owner or comp_in.managing_director_name,
        managing_director_name=comp_in.managing_director_name or comp_in.owner,
        description=comp_in.description,
        logo_filename=comp_in.logo_filename,
        db_name=target_db_name,
        db_host=comp_in.db_host or os.getenv("DB_HOST", "193.203.184.96"),
        db_port=comp_in.db_port or int(os.getenv("DB_PORT", 3306)),
        db_user=comp_in.db_user or os.getenv("DB_USER", "u528000132_ssms_user"),
        db_password_encrypted=comp_in.db_password or os.getenv("DB_PASSWORD", "Saravaa100%"),
        status="Provisioning",
        schema_version="1.0.0",
        created_at=now,
        updated_at=now
    )
    reg_db.add(new_company)
    reg_db.commit()
    reg_db.refresh(new_company)

    if not current_user.company_id:
        current_user.company_id = new_company.id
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
    if data.managing_director_name is not None:
        comp.managing_director_name = data.managing_director_name.strip() if data.managing_director_name else None
        if not comp.owner:
            comp.owner = comp.managing_director_name
    if data.description is not None:
        comp.description = data.description.strip() if data.description else None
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

    # Clean up permissions and company-scoped configuration tables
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
    users = reg_db.query(models.User).filter(
        (models.User.company_id == company_id) | (models.User.is_global_admin == True)
    ).all()

    # Preload roles map for role_id lookup
    roles = reg_db.query(models.Role).all()
    role_map = {r.name.lower(): r.id for r in roles}
    role_id_to_name = {r.id: r.name for r in roles}

    # Fetch company-specific role assignments from canonical user_roles
    ur_list = reg_db.query(models.UserRole).filter(
        models.UserRole.company_id == company_id,
        models.UserRole.is_active == True
    ).all()
    ur_map = {ur.user_id: ur for ur in ur_list}

    out = []
    for u in users:
        assigned_role_id = None
        assigned_role_name = None
        if u.id in ur_map and ur_map[u.id].role_id:
            assigned_role_id = ur_map[u.id].role_id
            assigned_role_name = role_id_to_name.get(assigned_role_id, u.role or "User")
        else:
            assigned_role_name = u.role or "User"
            assigned_role_id = role_map.get(assigned_role_name.lower(), 12)

        out.append(
            schemas.CompanyUserOut(
                id=u.id,
                company_id=u.company_id or company_id,
                user_id=u.id,
                username=u.username,
                role=assigned_role_name,
                role_id=assigned_role_id,
                created_at=u.created_at
            )
        )
    return out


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
            role_name = "OrgAdmin"
    elif role_name is not None:
        r = reg_db.query(models.Role).filter(models.Role.name == role_name).first()
        if r:
            role_id = r.id
        else:
            role_id = 2
    else:
        role_id = 2
        role_name = "OrgAdmin"

    u = reg_db.query(models.User).filter(models.User.id == data.user_id).first()
    if not u:
        raise HTTPException(status_code=404, detail="User not found.")

    u.company_id = company_id
    if role_name:
        u.role = role_name
    reg_db.commit()
    reg_db.refresh(u)

    # Persist in standardized user_roles
    is_org_admin = (role_name == "OrgAdmin" or (role_obj and role_obj.code == "org_admin"))
    ur = reg_db.query(models.UserRole).filter(
        models.UserRole.company_id == company_id,
        models.UserRole.user_id == data.user_id
    ).first()
    if ur:
        ur.role_id = role_id
        ur.is_org_admin = is_org_admin
        ur.is_active = True
    else:
        ur = models.UserRole(
            company_id=company_id,
            user_id=data.user_id,
            role_id=role_id,
            is_org_admin=is_org_admin,
            start_date=datetime.datetime.now(datetime.timezone.utc),
            is_active=True
        )
        reg_db.add(ur)

    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="UPDATE_COMPANY_USER_ROLE",
        entity_type="user",
        entity_id=str(u.id),
        company_id=company_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"assigned_user_id": data.user_id, "role": role_name, "role_id": role_id}
    )

    return schemas.CompanyUserOut(
        id=u.id,
        company_id=company_id,
        user_id=u.id,
        username=u.username,
        role=u.role or "User",
        role_id=role_id,
        created_at=u.created_at
    )


@router.delete("/companies/{company_id}/users/{user_id}")
def remove_user_from_company(
    company_id: int,
    user_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    u = reg_db.query(models.User).filter(models.User.id == user_id).first()
    if u and u.company_id == company_id:
        u.company_id = None
        reg_db.commit()

    # Remove company role assignment
    reg_db.query(models.UserCompanyPermission).filter(
        models.UserCompanyPermission.company_id == company_id,
        models.UserCompanyPermission.user_id == user_id
    ).delete()

    reg_db.query(models.UserRole).filter(
        models.UserRole.company_id == company_id,
        models.UserRole.user_id == user_id
    ).delete()
    reg_db.commit()

    AuditService.log(
        db=reg_db,
        action="REVOKE_COMPANY_USER_ASSIGNMENT",
        entity_type="user",
        entity_id=str(user_id),
        company_id=company_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"removed_user_id": user_id}
    )

    return {"status": "success", "message": "User removed from company."}


@router.get("/permissions", response_model=List[schemas.PermissionOut])
def list_system_permissions(
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    return reg_db.query(models.Permission).all()


@router.post("/permissions", response_model=schemas.PermissionOut, status_code=status.HTTP_201_CREATED)
def create_permission(
    perm_in: schemas.PermissionCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    mod = perm_in.module or perm_in.page_name.lower().replace(" ", "_")
    act = perm_in.action.lower().strip()
    perm_code = f"{mod}.{act}"
    
    existing = reg_db.query(models.Permission).filter(
        models.Permission.permission_code == perm_code
    ).first()
    if existing:
        raise HTTPException(status_code=400, detail="Permission with this code already exists.")
        
    p = models.Permission(
        page_name=perm_in.page_name.strip(),
        action=act,
        module=mod,
        description=perm_in.description or f"{act.capitalize()} operations on {perm_in.page_name}",
        permission_code=perm_code
    )
    reg_db.add(p)
    reg_db.commit()
    reg_db.refresh(p)
    return p


@router.put("/permissions/{permission_id}", response_model=schemas.PermissionOut)
def update_permission(
    permission_id: int,
    perm_in: schemas.PermissionUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    p = reg_db.query(models.Permission).filter(models.Permission.id == permission_id).first()
    if not p:
        raise HTTPException(status_code=404, detail="Permission not found.")
        
    if perm_in.page_name is not None:
        p.page_name = perm_in.page_name.strip()
    if perm_in.action is not None:
        p.action = perm_in.action.lower().strip()
    if perm_in.description is not None:
        p.description = perm_in.description.strip()
    if perm_in.module is not None:
        p.module = perm_in.module.strip()
    elif perm_in.page_name is not None:
        p.module = perm_in.page_name.lower().replace(" ", "_")
        
    if p.module and p.action:
        p.permission_code = f"{p.module}.{p.action}"
        
    reg_db.commit()
    reg_db.refresh(p)
    return p


@router.delete("/permissions/{permission_id}")
def delete_permission(
    permission_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    p = reg_db.query(models.Permission).filter(models.Permission.id == permission_id).first()
    if not p:
        raise HTTPException(status_code=404, detail="Permission not found.")
        
    reg_db.delete(p)
    reg_db.commit()
    return {"message": "Permission deleted successfully."}



@router.put("/companies/{company_id}/users/{user_id}/permissions")
def update_user_company_permissions(
    company_id: int,
    user_id: int,
    update_data: schemas.UserCompanyPermissionOverridesUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Saves granular user-company role assignment or permission overrides."""
    if update_data.role_id is not None:
        # Sync to canonical models.UserRole
        role_obj = reg_db.query(models.Role).filter(models.Role.id == update_data.role_id).first()
        is_oa = (role_obj and (role_obj.code == "org_admin" or role_obj.name == "OrgAdmin"))
        ur = reg_db.query(models.UserRole).filter(
            models.UserRole.company_id == company_id,
            models.UserRole.user_id == user_id
        ).first()
        if ur:
            ur.role_id = update_data.role_id
            ur.is_org_admin = is_oa
            ur.is_active = True
        else:
            ur = models.UserRole(
                company_id=company_id,
                user_id=user_id,
                role_id=update_data.role_id,
                is_org_admin=is_oa,
                start_date=datetime.datetime.now(datetime.timezone.utc),
                is_active=True
            )
            reg_db.add(ur)

        reg_db.commit()

    effective = list(RBACService.get_user_effective_permissions(reg_db, user_id, company_id))

    AuditService.log(
        db=reg_db,
        action="UPDATE_USER_COMPANY_ROLE",
        entity_type="user_company_permissions",
        entity_id=f"{company_id}_{user_id}",
        company_id=company_id,
        user_id=current_user.id,
        username=current_user.username,
        details={"target_user_id": user_id, "role_id": update_data.role_id}
    )

    return {"status": "success", "effective_permissions": effective}


@router.get("/companies/{company_id}/user-roles", response_model=List[schemas.UserRoleOut])
def list_company_user_roles(
    company_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Lists structured user role memberships for a company with temporal and active status."""
    query = (
        reg_db.query(models.UserRole)
        .filter(models.UserRole.company_id == company_id)
        .all()
    )
    result = []
    for ur in query:
        u = reg_db.query(models.User).filter(models.User.id == ur.user_id).first()
        r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
        c = reg_db.query(models.Company).filter(models.Company.id == ur.company_id).first()
        result.append(schemas.UserRoleOut(
            user_role_id=ur.user_role_id,
            organization_id=ur.organization_id or (c.organization_id if c and c.organization_id else (c.organisation_id if c else None)),
            company_id=ur.company_id,
            user_id=ur.user_id,
            role_id=ur.role_id,
            is_org_admin=bool(ur.is_org_admin),
            start_date=ur.start_date,
            end_date=ur.end_date,
            status=ur.status or ("Active" if ur.is_active else "Inactive"),
            is_active=bool(ur.is_active),
            username=u.username if u else None,
            role_name=r.name if r else None,
            company_name=c.name if c else None,
            created_at=ur.created_at,
            updated_at=ur.updated_at
        ))
    return result


@router.post("/companies/{company_id}/user-roles", response_model=schemas.UserRoleOut, status_code=status.HTTP_201_CREATED)
def assign_user_role(
    company_id: int,
    ur_in: schemas.UserRoleCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Assigns or updates a structured user role with temporal dates and cross-organization validation."""
    c = reg_db.query(models.Company).filter(models.Company.id == company_id).first()
    if not c:
        raise HTTPException(status_code=404, detail="Company not found.")
    target_user = reg_db.query(models.User).filter(models.User.id == ur_in.user_id).first()
    if not target_user:
        raise HTTPException(status_code=404, detail="User not found.")

    # Cross-organization validation & graceful organization synchronization
    u_org = target_user.organization_id or getattr(target_user, 'org_id', None)
    c_org = c.organization_id or getattr(c, 'organisation_id', None) or 1
    if u_org is None:
        target_user.organization_id = c_org
        u_org = c_org
    elif u_org != c_org:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Cross-organization assignment rejected: User belongs to Organization #{u_org} while Company belongs to Organization #{c_org}."
        )

    role = None
    if ur_in.role_id is not None:
        role = reg_db.query(models.Role).filter(models.Role.id == ur_in.role_id).first()
        if not role:
            raise HTTPException(status_code=404, detail="Role not found.")
        r_org = role.organization_id or getattr(role, 'org_id', None)
        if r_org and c_org and r_org != c_org and role.scope not in ("system", "global"):
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail=f"Cross-organization assignment rejected: Role belongs to Organization #{r_org} while Company belongs to Organization #{c_org}."
            )

    is_oa = bool((role and (role.code == "org_admin" or role.name == "OrgAdmin")) or ur_in.is_org_admin)
    st_date = ur_in.start_date or datetime.datetime.now(datetime.timezone.utc)
    org_id = ur_in.organization_id or c_org or u_org
    st_val = ur_in.status or ("Active" if ur_in.is_active else "Inactive")

    # Prevent duplicate active assignments for the same user and company
    existing = reg_db.query(models.UserRole).filter(
        models.UserRole.company_id == company_id,
        models.UserRole.user_id == ur_in.user_id
    ).first()

    if existing:
        existing.organization_id = org_id
        existing.role_id = ur_in.role_id
        existing.is_org_admin = is_oa
        existing.start_date = st_date
        existing.end_date = ur_in.end_date
        existing.status = st_val
        existing.is_active = ur_in.is_active
        ur_obj = existing
    else:
        ur_obj = models.UserRole(
            organization_id=org_id,
            company_id=company_id,
            user_id=ur_in.user_id,
            role_id=ur_in.role_id,
            is_org_admin=is_oa,
            start_date=st_date,
            end_date=ur_in.end_date,
            status=st_val,
            is_active=ur_in.is_active
        )
        reg_db.add(ur_obj)

    # Sync user company_id and role
    target_user.company_id = company_id
    if role:
        target_user.role = role.name



    reg_db.commit()
    reg_db.refresh(ur_obj)

    return schemas.UserRoleOut(
        user_role_id=ur_obj.user_role_id,
        organization_id=ur_obj.organization_id,
        company_id=ur_obj.company_id,
        user_id=ur_obj.user_id,
        role_id=ur_obj.role_id,
        is_org_admin=bool(ur_obj.is_org_admin),
        start_date=ur_obj.start_date,
        end_date=ur_obj.end_date,
        status=ur_obj.status or ("Active" if ur_obj.is_active else "Inactive"),
        is_active=bool(ur_obj.is_active),
        username=target_user.username,
        role_name=role.name if role else None,
        company_name=c.name if c else None,
        created_at=ur_obj.created_at,
        updated_at=ur_obj.updated_at
    )


@router.get("/user-roles", response_model=List[schemas.UserRoleOut])
def list_all_user_roles(
    company_id: Optional[int] = None,
    user_id: Optional[int] = None,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Lists structured user role memberships across companies with optional filtering."""
    query = reg_db.query(models.UserRole)
    if company_id is not None:
        query = query.filter(models.UserRole.company_id == company_id)
    if user_id is not None:
        query = query.filter(models.UserRole.user_id == user_id)

    records = query.order_by(models.UserRole.user_role_id.desc()).all()
    result = []
    for ur in records:
        u = reg_db.query(models.User).filter(models.User.id == ur.user_id).first()
        r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
        c = reg_db.query(models.Company).filter(models.Company.id == ur.company_id).first()
        result.append(schemas.UserRoleOut(
            user_role_id=ur.user_role_id,
            organization_id=ur.organization_id or (c.organization_id if c and c.organization_id else (c.organisation_id if c else None)),
            company_id=ur.company_id,
            user_id=ur.user_id,
            role_id=ur.role_id,
            is_org_admin=bool(ur.is_org_admin),
            start_date=ur.start_date,
            end_date=ur.end_date,
            status=ur.status or ("Active" if ur.is_active else "Inactive"),
            is_active=bool(ur.is_active),
            username=u.username if u else None,
            role_name=r.name if r else None,
            company_name=c.name if c else None,
            created_at=ur.created_at,
            updated_at=ur.updated_at
        ))
    return result


@router.post("/user-roles", response_model=schemas.UserRoleOut, status_code=status.HTTP_201_CREATED)
def create_or_update_user_role(
    ur_in: schemas.UserRoleCreate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Assigns or updates a structured user role."""
    if not ur_in.company_id:
        raise HTTPException(status_code=400, detail="company_id is required for assignment.")
    return assign_user_role(company_id=ur_in.company_id, ur_in=ur_in, current_user=current_user, reg_db=reg_db)


@router.patch("/user-roles/{user_role_id}", response_model=schemas.UserRoleOut)
def patch_user_role(
    user_role_id: int,
    patch_data: schemas.UserRoleUpdate,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Updates active status, role, or dates of a user role assignment."""
    ur = reg_db.query(models.UserRole).filter(models.UserRole.user_role_id == user_role_id).first()
    if not ur:
        raise HTTPException(status_code=404, detail="UserRole assignment not found.")

    if patch_data.role_id is not None:
        role = reg_db.query(models.Role).filter(models.Role.id == patch_data.role_id).first()
        if not role:
            raise HTTPException(status_code=404, detail="Role not found.")
        ur.role_id = patch_data.role_id
    if patch_data.is_org_admin is not None:
        ur.is_org_admin = patch_data.is_org_admin
    if patch_data.start_date is not None:
        ur.start_date = patch_data.start_date
    if patch_data.end_date is not None:
        ur.end_date = patch_data.end_date
    if patch_data.is_active is not None:
        ur.is_active = patch_data.is_active

    reg_db.commit()
    reg_db.refresh(ur)

    u = reg_db.query(models.User).filter(models.User.id == ur.user_id).first()
    r = reg_db.query(models.Role).filter(models.Role.id == ur.role_id).first()
    c = reg_db.query(models.Company).filter(models.Company.id == ur.company_id).first()

    return schemas.UserRoleOut(
        user_role_id=ur.user_role_id,
        organization_id=ur.organization_id,
        company_id=ur.company_id,
        user_id=ur.user_id,
        role_id=ur.role_id,
        is_org_admin=bool(ur.is_org_admin),
        start_date=ur.start_date,
        end_date=ur.end_date,
        status=ur.status or ("Active" if ur.is_active else "Inactive"),
        is_active=bool(ur.is_active),
        username=u.username if u else None,
        role_name=r.name if r else None,
        company_name=c.name if c else None,
        created_at=ur.created_at,
        updated_at=ur.updated_at
    )


@router.delete("/user-roles/{user_role_id}")
def delete_user_role(
    user_role_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    reg_db: Session = Depends(get_registry_db)
):
    """Deletes a structured user role assignment."""
    ur = reg_db.query(models.UserRole).filter(models.UserRole.user_role_id == user_role_id).first()
    if not ur:
        raise HTTPException(status_code=404, detail="UserRole assignment not found.")

    reg_db.delete(ur)
    reg_db.commit()
    return {"message": "User role assignment deleted successfully."}

