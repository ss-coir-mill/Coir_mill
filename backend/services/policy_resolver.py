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
- Multi-verifier approval conditions (any_one, all_assigned, minimum_approvals)
- Anti-Self Verification (Separation of Duties)
"""

import json
from typing import Dict, Any, List, Optional, Tuple, Set
from sqlalchemy.orm import Session
from sqlalchemy import text
import models
from permission_registry import MASTER_PERMISSIONS, PermissionDef


# Mapping from database tables to canonical section and default process codes
TABLE_MAPPINGS: Dict[str, Dict[str, str]] = {
    "employees": {"module": "hr", "section": "Employees", "default_process": "hr.employees.create"},
    "attendances": {"module": "hr", "section": "Attendance", "default_process": "hr.attendance.mark"},
    "wage_records": {"module": "hr", "section": "Job Work", "default_process": "hr.job_work.create"},
    "payrolls": {"module": "hr", "section": "Payroll", "default_process": "hr.payroll.create"},
    "vendors": {"module": "purchases", "section": "Vendors", "default_process": "purchases.vendors.create"},
    "raw_material_purchases": {"module": "purchases", "section": "Purchases", "default_process": "purchases.purchases.create"},
    "customers": {"module": "sales", "section": "Customers", "default_process": "sales.customers.create"},
    "invoices": {"module": "sales", "section": "Invoicing", "default_process": "sales.invoicing.create"},
    "gst_invoices": {"module": "sales", "section": "Invoicing", "default_process": "sales.invoicing.create"},
    "inventory_adjustments": {"module": "inventory", "section": "Adjustments", "default_process": "inventory.adjustments.create"},
    "production_entries": {"module": "production", "section": "Daily Processing", "default_process": "production.daily_processing.create"},
    "assets": {"module": "assets", "section": "Asset Register", "default_process": "assets.register.create"},
    "asset_maintenances": {"module": "assets", "section": "Maintenance", "default_process": "assets.maintenance.create"},
    "transactions": {"module": "ledger", "section": "Daily Ledger", "default_process": "ledger.daily_ledger.create"},
    "vouchers": {"module": "ledger", "section": "Daily Ledger", "default_process": "ledger.daily_ledger.create"},
    "accounts": {"module": "ledger", "section": "Payment Accounts", "default_process": "ledger.accounts.create"},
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
    def resolve_effective_policy(
        cls,
        db: Session,
        company_id: int,
        entity_type: str,
        process_code: Optional[str] = None
    ) -> Optional[models.VerificationPolicy]:
        """
        Resolves the single authoritative policy using deterministic precedence:
        Level 3 (Process) > Level 2 (Section) > Level 1 (Global).
        """
        active_policies = db.query(models.VerificationPolicy).filter(
            models.VerificationPolicy.company_id == company_id,
            models.VerificationPolicy.status == "active"
        ).order_by(models.VerificationPolicy.id.desc()).all()

        if not active_policies:
            return None

        tbl_info = TABLE_MAPPINGS.get(entity_type.lower(), {})
        target_sec = tbl_info.get("section")
        effective_process_code = process_code or tbl_info.get("default_process")

        process_policy = None
        section_policy = None
        global_policy = None

        for pol in active_policies:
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
            return process_policy
        if section_policy:
            return section_policy
        if global_policy:
            return global_policy

        return None

    @classmethod
    def get_policy_assigned_verifier_ids(cls, db: Session, policy_id: int) -> List[int]:
        """Returns the list of user IDs assigned as verifiers to the policy."""
        rows = db.query(models.VerificationPolicyVerifier.user_id).filter(
            models.VerificationPolicyVerifier.policy_id == policy_id
        ).all()
        return [r[0] for r in rows]

    @classmethod
    def check_approval_condition(
        cls,
        db: Session,
        company_id: int,
        entity_type: str,
        entity_id: int,
        policy: models.VerificationPolicy
    ) -> Tuple[bool, int, int, List[int]]:
        """
        Evaluates whether the record has fulfilled the policy's approval condition.
        Returns (is_satisfied, current_approval_count, required_count, approved_verifier_ids).
        """
        assigned_verifier_ids = cls.get_policy_assigned_verifier_ids(db, policy.id)
        
        # Query distinct approved verifiers
        approvals = db.query(models.RecordVerificationApproval).filter(
            models.RecordVerificationApproval.company_id == company_id,
            models.RecordVerificationApproval.target_table == entity_type,
            models.RecordVerificationApproval.target_record_id == entity_id,
            models.RecordVerificationApproval.decision == "APPROVED"
        ).all()

        approved_verifier_ids = [a.verifier_id for a in approvals]
        # Filter to only assigned verifiers if policy has assigned verifiers
        if assigned_verifier_ids:
            valid_approved_ids = [uid for uid in approved_verifier_ids if uid in assigned_verifier_ids]
        else:
            valid_approved_ids = approved_verifier_ids

        distinct_valid_count = len(set(valid_approved_ids))
        total_assigned = len(assigned_verifier_ids)

        condition = (policy.approval_condition or "any_one").lower()

        if condition == "all_assigned":
            req_count = total_assigned if total_assigned > 0 else 1
            satisfied = (distinct_valid_count >= req_count and (not assigned_verifier_ids or set(assigned_verifier_ids).issubset(set(valid_approved_ids))))
        elif condition == "minimum_approvals":
            req_count = max(1, policy.min_approvals or 1)
            satisfied = (distinct_valid_count >= req_count)
        else:  # "any_one"
            req_count = 1
            satisfied = (distinct_valid_count >= 1)

        return (satisfied, distinct_valid_count, req_count, list(set(valid_approved_ids)))
