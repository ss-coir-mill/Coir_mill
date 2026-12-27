from pydantic import BaseModel, Field, field_validator
from typing import Optional, List, Dict, Any, Union
from datetime import datetime, date

# ==========================================
# Organisation Schemas
# ==========================================

class OrganisationBase(BaseModel):
    name: str = Field(..., min_length=2, max_length=255)
    code: Optional[str] = Field(None, max_length=50)
    founder_name: Optional[str] = None
    logo_filename: Optional[str] = None
    description: Optional[str] = None
    phone: Optional[str] = None
    email: Optional[str] = None
    address: Optional[str] = None
    date_format: Optional[str] = "dd/MM/yyyy"
    currency_symbol: Optional[str] = "₹"
    currency_code: Optional[str] = "INR"
    format_preferences: Optional[Dict[str, Any]] = None

    @field_validator('code', mode='before')
    @classmethod
    def sanitize_code(cls, v):
        if isinstance(v, str) and not v.strip():
            return None
        return v.strip().upper() if isinstance(v, str) else v

class OrganisationCreate(OrganisationBase):
    pass

class OrganisationUpdate(BaseModel):
    name: Optional[str] = None
    code: Optional[str] = None
    founder_name: Optional[str] = None
    logo_filename: Optional[str] = None
    description: Optional[str] = None
    phone: Optional[str] = None
    email: Optional[str] = None
    address: Optional[str] = None
    date_format: Optional[str] = None
    currency_symbol: Optional[str] = None
    currency_code: Optional[str] = None
    status: Optional[str] = None


class OrganizationFormatSettingsUpdate(BaseModel):
    date_format: str = Field(..., min_length=4, max_length=32)
    currency_symbol: str = Field(..., min_length=1, max_length=16)
    currency_code: Optional[str] = Field(default="INR", max_length=16)
    preferences: Optional[Dict[str, Any]] = None
    apply_globally: Optional[bool] = False

class GlobalFormatSettingsUpdate(BaseModel):
    date_format: str = Field(default="dd/MM/yyyy", min_length=4, max_length=32)
    currency_symbol: str = Field(default="₹", min_length=1, max_length=16)
    currency_code: Optional[str] = Field(default="INR", max_length=16)
    preferences: Optional[Dict[str, Any]] = None
    reset_to_default: Optional[bool] = False


class OrganisationOut(OrganisationBase):
    id: int
    status: str
    global_format_enforced: Optional[bool] = False
    created_at: Optional[Union[datetime, str]] = None
    updated_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True


# ==========================================
# Company Schemas
# ==========================================

class CompanyBase(BaseModel):
    name: str = Field(..., min_length=2, max_length=255)
    code: Optional[str] = Field(None, min_length=2, max_length=50)
    address: Optional[str] = None
    phone: Optional[str] = None
    gst: Optional[str] = None
    email: Optional[str] = None
    owner: Optional[str] = None
    managing_director_name: Optional[str] = None
    description: Optional[str] = None
    logo_filename: Optional[str] = None

class CompanyCreate(CompanyBase):
    organisation_id: Optional[int] = 1
    db_name: Optional[str] = None
    db_host: Optional[str] = None
    db_port: Optional[int] = 3306
    db_user: Optional[str] = None
    db_password: Optional[str] = None

class CompanyUpdate(BaseModel):
    name: Optional[str] = None
    code: Optional[str] = None
    organisation_id: Optional[int] = None
    status: Optional[str] = None
    address: Optional[str] = None
    phone: Optional[str] = None
    gst: Optional[str] = None
    email: Optional[str] = None
    owner: Optional[str] = None
    managing_director_name: Optional[str] = None
    description: Optional[str] = None
    logo_filename: Optional[str] = None

class CompanyOut(CompanyBase):
    id: int
    organisation_id: Optional[int] = None
    db_name: Optional[str] = None
    status: str
    schema_version: Optional[str] = "1.0.0"

    provisioning_error: Optional[str] = None
    created_at: Optional[Union[datetime, str]] = None
    updated_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True

class CompanyDetailOut(CompanyOut):
    role: Optional[str] = None
    permissions: List[str] = []


# ==========================================
# RBAC & Membership Schemas
# ==========================================

class PermissionBase(BaseModel):
    page_name: Optional[str] = None
    name: Optional[str] = None
    screen: Optional[str] = None
    tab_name: Optional[str] = None
    action: str
    description: Optional[str] = None
    module: Optional[str] = None
    scope: Optional[str] = "company"
    is_active: Optional[bool] = True

class PermissionCreate(PermissionBase):
    permission_code: Optional[str] = None

class PermissionUpdate(BaseModel):
    name: Optional[str] = None
    screen: Optional[str] = None
    tab_name: Optional[str] = None
    page_name: Optional[str] = None
    action: Optional[str] = None
    description: Optional[str] = None
    module: Optional[str] = None
    scope: Optional[str] = None
    is_active: Optional[bool] = None

class PermissionOut(BaseModel):
    id: int
    permission_id: Optional[int] = None
    permission_code: Optional[str] = None
    name: Optional[str] = None
    screen: Optional[str] = None
    tab_name: Optional[str] = None
    page_name: Optional[str] = None
    action: str
    module: Optional[str] = None
    description: Optional[str] = None
    scope: Optional[str] = "company"
    is_active: Optional[bool] = True

    class Config:
        from_attributes = True

class RoleBase(BaseModel):
    name: str = Field(..., min_length=2, max_length=100)
    code: Optional[str] = Field(None, min_length=2, max_length=50)
    scope: str = Field(default="organisation")  # system, organisation, company
    organisation_id: Optional[int] = None
    company_id: Optional[int] = None
    description: Optional[str] = None
    status: str = Field(default="Active")
    is_active: Optional[bool] = True

class RoleCreate(RoleBase):
    permission_ids: Optional[List[int]] = []
    company_ids: Optional[List[int]] = None

class RoleUpdate(BaseModel):
    name: Optional[str] = None
    description: Optional[str] = None
    status: Optional[str] = None
    scope: Optional[str] = None
    organisation_id: Optional[int] = None
    company_id: Optional[int] = None
    permission_ids: Optional[List[int]] = None
    company_ids: Optional[List[int]] = None

class RoleOut(RoleBase):
    id: int
    is_system_role: bool = False
    created_at: Optional[Union[datetime, str]] = None
    updated_at: Optional[Union[datetime, str]] = None
    permissions: List[PermissionOut] = []
    company_ids: List[int] = []
    assigned_users_count: int = 0
    permissions_count: int = 0
    organisation_name: Optional[str] = None
    company_name: Optional[str] = None

    class Config:
        from_attributes = True

class UserEffectivePermissionsOut(BaseModel):
    user_id: int
    username: str
    name: Optional[str] = None
    company_id: int
    company_name: Optional[str] = None
    role_id: Optional[int] = None
    role_name: Optional[str] = None
    assigned_role_name: Optional[str] = None
    role_scope: Optional[str] = None
    is_system_admin: bool = False
    is_read_only: bool = False
    assigned_roles: List[Dict[str, Any]] = []
    effective_permissions: List[str] = []
    capabilities: List[Dict[str, Any]] = []

    class Config:
        from_attributes = True

class RolePermissionsUpdate(BaseModel):
    permission_ids: List[int]

class UserPermissionsUpdate(BaseModel):
    permission_ids: List[int]
    company_id: Optional[int] = None

class UserEffectivePermissionConfigOut(BaseModel):
    user_id: int
    company_id: int = 0
    base_role_id: Optional[int] = None
    base_role_name: Optional[str] = None
    base_role_scope: Optional[str] = None
    base_permission_ids: List[int] = []
    effective_permission_ids: List[int] = []
    granted_override_ids: List[int] = []
    revoked_override_ids: List[int] = []
    has_custom_overrides: bool = False

class CompanyUserCreate(BaseModel):
    user_id: int
    role: Optional[str] = None
    role_id: Optional[int] = None

class CompanyUserUpdate(BaseModel):
    role: Optional[str] = None
    role_id: Optional[int] = None

class CompanyUserOut(BaseModel):
    id: int
    company_id: int
    user_id: int
    username: Optional[str] = None
    role: Optional[str] = None
    role_id: Optional[int] = None
    created_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True

class UserCompanyPermissionOverride(BaseModel):
    permission_id: Optional[int] = None
    is_granted: bool = True

class UserCompanyPermissionOverridesUpdate(BaseModel):
    role_id: Optional[int] = None
    overrides: Optional[List[UserCompanyPermissionOverride]] = None

class UserCompanyPermissionOut(BaseModel):
    id: int
    company_id: int
    user_id: int
    role_id: int
    role: Optional[str] = None
    username: Optional[str] = None

    class Config:
        from_attributes = True

class OrganisationUserCreate(BaseModel):
    user_id: int
    role: Optional[str] = "OrgMember"
    role_id: Optional[int] = None

class OrganisationUserOut(BaseModel):
    id: int
    organisation_id: int
    user_id: int
    username: Optional[str] = None
    role: Optional[str] = None
    role_id: Optional[int] = None
    created_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True

class UserRoleBase(BaseModel):
    organization_id: Optional[int] = None
    company_id: Optional[int] = None
    user_id: int
    role_id: Optional[int] = None
    is_org_admin: bool = False
    start_date: Optional[Union[datetime, date, str]] = None
    end_date: Optional[Union[datetime, date, str]] = None
    status: Optional[str] = "Active"
    is_active: bool = True

class UserRoleCreate(UserRoleBase):
    pass

class UserRoleUpdate(BaseModel):
    role_id: Optional[int] = None
    is_org_admin: Optional[bool] = None
    start_date: Optional[Union[datetime, date, str]] = None
    end_date: Optional[Union[datetime, date, str]] = None
    status: Optional[str] = None
    is_active: Optional[bool] = None

class UserRoleOut(UserRoleBase):
    user_role_id: int
    username: Optional[str] = None
    role_name: Optional[str] = None
    company_name: Optional[str] = None
    created_at: Optional[Union[datetime, str]] = None
    updated_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True

class UserProfileOut(BaseModel):
    id: int
    username: str
    name: Optional[str] = None
    email: Optional[str] = None
    designation: Optional[str] = None
    phone: Optional[str] = None
    profile_pic: Optional[str] = None
    role: str
    is_global_admin: bool = False
    organisations: List[OrganisationOut] = []
    companies: List[CompanyDetailOut] = []
    permissions: List[str] = []
    global_format_settings: Optional[Dict[str, Any]] = None

    class Config:
        from_attributes = True

class ConfigItemBase(BaseModel):
    category: str
    name: str
    scope: str = "company"  # global, organisation, company
    organisation_id: Optional[int] = None
    company_id: Optional[int] = None
    status: str = "Active"
    sort_order: Optional[int] = 0
    description: Optional[str] = None
    extra_data: Optional[str] = None

class ConfigItemCreate(ConfigItemBase):
    pass

class ConfigItemUpdate(BaseModel):
    name: Optional[str] = None
    category: Optional[str] = None
    status: Optional[str] = None
    sort_order: Optional[int] = None
    description: Optional[str] = None
    extra_data: Optional[str] = None
    scope: Optional[str] = None

class ConfigItemOut(ConfigItemBase):
    id: int
    created_at: Optional[Union[datetime, str]] = None
    updated_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True

class AuditLogOut(BaseModel):
    id: int
    organisation_id: Optional[int] = None
    company_id: Optional[int] = None
    company_name: Optional[str] = None
    organisation_name: Optional[str] = None
    user_id: Optional[int] = None
    username: Optional[str] = None
    actor_name: Optional[str] = None
    actor_profile_pic: Optional[str] = None
    action: str
    action_label: Optional[str] = None
    module: Optional[str] = None
    entity_type: Optional[str] = None
    entity_name: Optional[str] = None
    entity_id: Optional[str] = None
    entity_label: Optional[str] = None
    summary: Optional[str] = None
    changes: List[Dict[str, Any]] = []
    before_data: Optional[Dict[str, Any]] = None
    after_data: Optional[Dict[str, Any]] = None
    metadata: Optional[Dict[str, Any]] = None
    is_reversible: bool = False
    reversibility_reason: Optional[str] = None
    recycle_bin_item_id: Optional[int] = None
    details: Optional[str] = None
    created_at: Optional[Union[datetime, str]] = None

    class Config:
        from_attributes = True


class RecycleBinItemOut(BaseModel):
    id: int
    organisation_id: Optional[int] = None
    company_id: Optional[int] = None
    company_name: Optional[str] = None
    module: str
    entity_type: str
    entity_name: Optional[str] = None
    entity_id: str
    entity_label: str
    action: str
    record_kind: str
    restore_strategy: str
    status: str
    summary: Optional[str] = None
    snapshot_preview: Optional[Dict[str, Any]] = None
    deleted_by_user_id: Optional[int] = None
    deleted_by_username: Optional[str] = None
    deleted_by_name: Optional[str] = None
    deleted_by_profile_pic: Optional[str] = None
    deleted_at: Optional[Union[datetime, str]] = None
    restored_by_user_id: Optional[int] = None
    restored_by_username: Optional[str] = None
    restored_at: Optional[Union[datetime, str]] = None
    reversal_ref: Optional[str] = None
    audit_log_id: Optional[int] = None
    can_restore: bool = True
    non_restorable_reason: Optional[str] = None

    class Config:
        from_attributes = True
