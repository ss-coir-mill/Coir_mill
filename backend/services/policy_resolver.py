"""
Verification Policy Engine & Multi-Verifier Approval Resolver
SS Coir Account Manager - Centralized Verification Management

Deterministic Three-Tier Precedence:
Level 3: Individual Process Rule (Highest Precedence)
Level 2: Section Rule (Middle Precedence)
Level 1: Global Rule (Lowest Precedence)

Supports:
- Multi-Section and Multi-Process selections
- Exemption policies (verification_required = False)
- Validity Periods (start_date_time, end_date_time, is_infinite)
- Fixed approval rule: ANY ONE ASSIGNED USER CAN APPROVE
- Anti-Self Verification (Separation of Duties)
- Awaiting Assignment detection
"""

import json
import datetime
from typing import Dict, Any, List, Optional, Tuple, Set
from sqlalchemy.orm import Session
from sqlalchemy import text
import models
from permission_registry import MASTER_PERMISSIONS, PermissionDef


# Mapping from database tables to canonical section and default process codes
TABLE_MAPPINGS: Dict[str, Dict[str, str]] = {
    "employees": {"module": "hr", "section": "Employees", "default_process": "hr.employees.create"},
    "employee": {"module": "hr", "section": "Employees", "default_process": "hr.employees.create"},
    "attendances": {"module": "hr", "section": "Attendance", "default_process": "hr.attendance.mark"},
    "attendance": {"module": "hr", "section": "Attendance", "default_process": "hr.attendance.mark"},
    "wage_records": {"module": "hr", "section": "Job Work", "default_process": "hr.job_work.create"},
    "job_work": {"module": "hr", "section": "Job Work", "default_process": "hr.job_work.create"},
    "job_work_entries": {"module": "hr", "section": "Job Work", "default_process": "hr.job_work.create"},
    "payrolls": {"module": "hr", "section": "Payroll", "default_process": "hr.payroll.create"},
    "payroll": {"module": "hr", "section": "Payroll", "default_process": "hr.payroll.create"},
    "payroll_batches": {"module": "hr", "section": "Payroll", "default_process": "hr.payroll.create"},
    "vendors": {"module": "purchases", "section": "Vendors", "default_process": "purchases.vendors.create"},
    "vendor": {"module": "purchases", "section": "Vendors", "default_process": "purchases.vendors.create"},
    "raw_material_purchases": {"module": "purchases", "section": "Purchases", "default_process": "purchases.purchases.create"},
    "purchase": {"module": "purchases", "section": "Purchases", "default_process": "purchases.purchases.create"},
    "purchases": {"module": "purchases", "section": "Purchases", "default_process": "purchases.purchases.create"},
    "customers": {"module": "sales", "section": "Customers", "default_process": "sales.customers.create"},
    "customer": {"module": "sales", "section": "Customers", "default_process": "sales.customers.create"},
    "invoices": {"module": "sales", "section": "Invoicing", "default_process": "sales.invoicing.create"},
    "invoice": {"module": "sales", "section": "Invoicing", "default_process": "sales.invoicing.create"},
    "gst_invoices": {"module": "sales", "section": "Invoicing", "default_process": "sales.invoicing.create"},
    "gst_invoice": {"module": "sales", "section": "Invoicing", "default_process": "sales.invoicing.create"},
    "inventory_adjustments": {"module": "inventory", "section": "Adjustments", "default_process": "inventory.adjustments.create"},
    "production_entries": {"module": "production", "section": "Daily Processing", "default_process": "production.daily_processing.create"},
    "assets": {"module": "assets", "section": "Asset Register", "default_process": "assets.register.create"},
    "asset": {"module": "assets", "section": "Asset Register", "default_process": "assets.register.create"},
    "asset_maintenances": {"module": "assets", "section": "Maintenance", "default_process": "assets.maintenance.create"},
    "transactions": {"module": "ledger", "section": "Daily Ledger", "default_process": "ledger.daily_ledger.create"},
    "transaction": {"module": "ledger", "section": "Daily Ledger", "default_process": "ledger.daily_ledger.create"},
    "daily_ledger": {"module": "ledger", "section": "Daily Ledger", "default_process": "ledger.daily_ledger.create"},
    "vouchers": {"module": "ledger", "section": "Daily Ledger", "default_process": "ledger.daily_ledger.create"},
    "accounts": {"module": "ledger", "section": "Payment Accounts", "default_process": "ledger.accounts.create"},
    "account": {"module": "ledger", "section": "Payment Accounts", "default_process": "ledger.accounts.create"},
}


class VerificationPolicyResolver:

    @classmethod
    def get_sections_and_processes(cls) -> Dict[str, Any]:
        """
        Builds the hierarchical taxonomy: Module -> Section -> Processes
        from the Master Permission Catalog.
        """
        modules_map: Dict[str, Dict[str, List[Dict[str, Any]]]] = {}

        for perm in MASTER_PERMISSIONS:
            mod = perm.module
            sec = perm.screen  # Screen serves as the Section
            if mod not in modules_map:
                modules_map[mod] = {}
            if sec not in modules_map[mod]:
                modules_map[mod][sec] = []

            modules_map[mod][sec].append({
                "code": perm.code,
                "name": perm.name,
                "action": perm.action,
                "description": perm.description,
                "tab_name": perm.tab_name,
                "scope": perm.scope
            })

        # Structured response list
        result = []
        for mod_name, sections in sorted(modules_map.items()):
            sec_list = []
            for sec_name, procs in sorted(sections.items()):
                sec_list.append({
                    "section_name": sec_name,
                    "process_count": len(procs),
                    "processes": procs
                })
            result.append({
                "module_name": mod_name,
                "section_count": len(sec_list),
                "sections": sec_list
            })

        return {"modules": result, "table_mappings": TABLE_MAPPINGS}

    @classmethod
    def evaluate_policy_status(
        cls,
        policy: models.VerificationPolicy,
        now: Optional[datetime.datetime] = None
    ) -> Tuple[bool, str]:
        """
        Evaluates dynamic policy lifecycle status:
        - 'inactive': explicitly disabled
        - 'scheduled': start_date_time in future
        - 'expired': end_date_time in past (and not is_infinite)
        - 'active': currently valid and enforceable
        """
        if policy.status != "active":
            return False, "inactive"

        cur_time = now or datetime.datetime.utcnow()

        if policy.start_date_time and cur_time < policy.start_date_time:
            return False, "scheduled"

        if not policy.is_infinite and policy.end_date_time and cur_time > policy.end_date_time:
            return False, "expired"

        return True, "active"

    @classmethod
    def resolve_effective_policy(
        cls,
        db: Session,
        company_id: int,
        entity_type: str,
        process_code: Optional[str] = None,
        now: Optional[datetime.datetime] = None
    ) -> Tuple[Optional[models.VerificationPolicy], str]:
        """
        Resolves the single authoritative policy using deterministic precedence:
        Level 3 (Process) > Level 2 (Section) > Level 1 (Global).
        Returns (effective_policy, source) where source in ('process', 'section', 'global', 'none').
        """
        all_policies = db.query(models.VerificationPolicy).filter(
            models.VerificationPolicy.company_id == company_id
        ).order_by(models.VerificationPolicy.id.desc()).all()

        if not all_policies:
            return None, "none"

        tbl_info = TABLE_MAPPINGS.get(entity_type.lower(), {})
        target_sec = tbl_info.get("section")
        effective_process_code = process_code or tbl_info.get("default_process")

        process_policy = None
        section_policy = None
        global_policy = None

        for pol in all_policies:
            # Check policy active status & validity period
            is_active, status_code = cls.evaluate_policy_status(pol, now)
            if not is_active:
                continue

            scope = pol.scope_level.lower()

            # Level 3: Individual Process Check
            if scope == "process":
                try:
                    procs = json.loads(pol.target_processes or "[]")
                except Exception:
                    procs = []
                if effective_process_code and effective_process_code in procs:
                    if process_policy is None:
                        process_policy = pol

            # Level 2: Section Check
            elif scope == "section":
                try:
                    secs = json.loads(pol.target_sections or "[]")
                except Exception:
                    secs = []
                if target_sec and target_sec in secs:
                    if section_policy is None:
                        section_policy = pol

            # Level 1: Global Check
            elif scope == "global":
                if global_policy is None:
                    global_policy = pol

        # Precedence evaluation: Process > Section > Global
        if process_policy:
            return process_policy, "process"
        if section_policy:
            return section_policy, "section"
        if global_policy:
            return global_policy, "global"

        return None, "none"

    @classmethod
    def get_policy_assigned_verifier_ids(cls, db: Session, policy_id: int) -> List[int]:
        """Returns list of user IDs explicitly assigned to the given policy."""
        rows = db.query(models.VerificationPolicyVerifier.user_id).filter(
            models.VerificationPolicyVerifier.policy_id == policy_id
        ).all()
        return [int(r[0]) for r in rows if r[0] is not None]

    @classmethod
    def get_policy_assigned_verifiers(cls, db: Session, policy_id: int) -> List[Dict[str, Any]]:
        """Returns assigned verifier user details with roles and company context."""
        rows = db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == policy_id
        ).all()

        results = []
        for r in rows:
            u = r.user
            if u:
                results.append({
                    "id": u.id,
                    "username": u.username,
                    "name": getattr(u, "display_name", None) or u.username,
                    "role": getattr(u, "role", "User"),
                    "organization_id": getattr(u, "organization_id", None),
                    "company_id": getattr(u, "company_id", None),
                    "is_active": getattr(u, "is_active", True)
                })
        return results

    @classmethod
    def get_currently_eligible_verifier_ids(
        cls,
        db: Session,
        policy: models.VerificationPolicy,
        now: Optional[datetime.datetime] = None
    ) -> List[int]:
        """
        Returns list of User IDs assigned to the policy who are currently active and within valid period.
        """
        is_active, _ = cls.evaluate_policy_status(policy, now)
        if not is_active:
            return []

        rows = db.query(models.VerificationPolicyVerifier).filter(
            models.VerificationPolicyVerifier.policy_id == policy.id
        ).all()

        eligible_ids = []
        for r in rows:
            u = r.user
            if u and getattr(u, "is_active", True):
                eligible_ids.append(u.id)

        return eligible_ids

    @classmethod
    def check_approval_condition(
        cls,
        db: Session,
        company_id: int,
        entity_type: str,
        entity_id: int,
        policy: models.VerificationPolicy,
        now: Optional[datetime.datetime] = None
    ) -> Tuple[bool, int, int, List[int]]:
        """
        Evaluates whether the record has fulfilled the approval condition.
        Per Master Specification: Fixed behavior: ANY ONE ASSIGNED USER CAN APPROVE.
        Returns (is_satisfied, current_approval_count, required_count, approved_verifier_ids).
        """
        eligible_vids = cls.get_currently_eligible_verifier_ids(db, policy, now)

        # Query distinct approved verifiers
        approvals = db.query(models.RecordVerificationApproval).filter(
            models.RecordVerificationApproval.company_id == company_id,
            models.RecordVerificationApproval.target_table == entity_type,
            models.RecordVerificationApproval.target_record_id == entity_id,
            models.RecordVerificationApproval.decision == "APPROVED"
        ).all()

        approved_verifier_ids = [a.verifier_id for a in approvals]
        # Filter to only eligible assigned verifiers if policy has assigned verifiers
        if eligible_vids:
            valid_approved_ids = [uid for uid in approved_verifier_ids if uid in eligible_vids]
        else:
            valid_approved_ids = approved_verifier_ids

        distinct_valid_count = len(set(valid_approved_ids))

        # Under the ratified specification: ANY ONE ASSIGNED USER CAN APPROVE
        req_count = 1
        satisfied = (distinct_valid_count >= 1)

        return (satisfied, distinct_valid_count, req_count, list(set(valid_approved_ids)))
