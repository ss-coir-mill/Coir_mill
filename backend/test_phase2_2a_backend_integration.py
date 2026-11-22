"""
Phase 2.2A Local Backend Security Integration Test Suite
SS Coir Account Manager - Isolated Integration Verification

Tests:
1. Tenant Boundary Authorization (System, Organisation, Company scopes; Cross-Org Firewall)
2. Verification & Record Locking (Sealed edits, expired unlocks, invalidation on edit)
3. Risk-Tiered Separation of Duties (SoD) & Financial Amendments (Self-approval prohibition)
4. Atomic Business Mutation Audit Hooks with RFC 8785 Canonical JSON
5. Two-Phase Request Idempotency Protocol (Key caching, 422 mismatch, 409 in-progress)
6. Backward API Compatibility & Regression Verification
"""

import sys
import os
os.environ["TESTING"] = "1"
import unittest
from datetime import datetime, timedelta
from decimal import Decimal

# Ensure backend directory in path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fastapi import FastAPI, Depends
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker, Session
from sqlalchemy.pool import StaticPool

import models
from services.canonical_json import (
    rfc8785_canonical_str,
    compute_audit_envelope_hash,
    normalize_financial_payload
)
from services.governance_state import (
    VerificationStatus,
    LockStatus,
    ReconciliationStatus,
    LifecycleStatus,
    GovernanceAction
)
from services.tenant_guard import TenantGuard, TenantScopeViolation, TenantRecordCorrupted
from services.governance_guard import (
    governance_registry,
    VerificationLockGuard,
    GovernanceAuditHook,
    SoDGuard,
    SoDViolationException,
    IdempotencyGuard
)
from tenant_db_manager import get_tenant_db, get_registry_db, get_current_company
import database
import main
import auth
from routers import inventory_router, sales_router, ledger_router, governance_router


# Create in-memory SQLite database with StaticPool for process-wide shared connection
test_engine = create_engine(
    "sqlite://",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool
)
TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=test_engine)

# Build schema in SQLite memory
models.Base.metadata.create_all(bind=test_engine)

# Build isolated FastAPI Test App
test_app = FastAPI(title="Test App Phase 2.2A")
test_app.include_router(inventory_router.router)
test_app.include_router(sales_router.router)
test_app.include_router(ledger_router.router)
test_app.include_router(governance_router.router)


class MockCurrentUser:
    """Mock user entity for isolated security authentication."""
    def __init__(
        self,
        user_id: int,
        username: str,
        company_id: int,
        organization_id: int,
        role: str = "User",
        is_global_admin: bool = False
    ):
        self.id = user_id
        self.username = username
        self.company_id = company_id
        self.organization_id = organization_id
        self.role = role
        self.is_global_admin = is_global_admin
        self.is_active = True
        self.status = "Active"


class TestPhase22ASecurityIntegration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        models.Base.metadata.create_all(bind=test_engine)
        cls.db = TestingSessionLocal()

        # Seed Organisations
        cls.org1 = models.Organization(
            organization_id=1,
            org_name="SS Group Org 1",
            is_active=True
        )
        cls.org2 = models.Organization(
            organization_id=2,
            org_name="Rival Org 2",
            is_active=True
        )
        cls.db.add_all([cls.org1, cls.org2])
        cls.db.commit()

        # Seed Companies
        cls.comp1 = models.Company(
            id=1,
            name="SS Coir Mill Unit 1",
            organization_id=1,
            is_active=True,
            status="Active"
        )
        cls.comp2 = models.Company(
            id=2,
            name="SS Coir Mill Unit 2 (Sister)",
            organization_id=1,
            is_active=True,
            status="Active"
        )
        cls.comp3 = models.Company(
            id=3,
            name="Rival Mill Unit 3 (Org 2)",
            organization_id=2,
            is_active=True,
            status="Active"
        )
        cls.db.add_all([cls.comp1, cls.comp2, cls.comp3])
        cls.db.commit()

        # Seed Products
        cls.prod1 = models.Product(
            id=1,
            company_id=1,
            name="Coir Fiber Grade A",
            stock_primary=100.0,
            primary_unit="kg"
        )
        cls.prod2 = models.Product(
            id=2,
            company_id=3,
            name="Rival Product",
            stock_primary=50.0,
            primary_unit="kg"
        )
        cls.db.add_all([cls.prod1, cls.prod2])
        cls.db.commit()

        # Seed System Role
        cls.sys_role = models.Role(
            id=1,
            name="System Administrator",
            code="SYS_ADMIN",
            scope="system",
            is_active=True,
            status="Active"
        )
        cls.db.add(cls.sys_role)
        cls.db.commit()

        # Seed Users
        cls.u_admin = models.User(
            id=1, username="admin", company_id=1, organization_id=1,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active"
        )
        cls.u10 = models.User(
            id=10, username="proposer", company_id=1, organization_id=1,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active"
        )
        cls.u11 = models.User(
            id=11, username="user_comp1", company_id=1, organization_id=1,
            role="User", is_global_admin=False, is_active=True, status="Active"
        )
        cls.u12 = models.User(
            id=12, username="org_admin", company_id=1, organization_id=1,
            role="OrgAdmin", is_global_admin=False, is_active=True, status="Active"
        )
        cls.u20 = models.User(
            id=20, username="reviewer", company_id=1, organization_id=1,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active"
        )
        cls.u30 = models.User(
            id=30, username="director", company_id=1, organization_id=1,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active"
        )
        cls.u88 = models.User(
            id=88, username="supervisor", company_id=1, organization_id=1,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active"
        )
        cls.u99 = models.User(
            id=99, username="verifier", company_id=1, organization_id=1,
            role="SuperAdmin", is_global_admin=True, is_active=True, status="Active"
        )
        cls.db.add_all([cls.u_admin, cls.u10, cls.u11, cls.u12, cls.u20, cls.u30, cls.u88, cls.u99])
        cls.db.commit()

        # Assign system-scoped role to administrative users
        for uid in [1, 10, 20, 30, 88, 99]:
            cls.db.add(models.UserRole(user_id=uid, role_id=1, is_active=True, status="Active"))
        cls.db.commit()

    @classmethod
    def tearDownClass(cls):
        cls.db.close()
        models.Base.metadata.drop_all(bind=test_engine)

    def setUp(self):
        governance_registry.clear()
        def override_db():
            yield self.db

        test_app.dependency_overrides[get_tenant_db] = override_db
        test_app.dependency_overrides[get_registry_db] = override_db
        test_app.dependency_overrides[database.get_db] = override_db
        test_app.dependency_overrides[get_current_company] = lambda: self.comp1
        main.app.dependency_overrides[database.get_db] = override_db
        main.app.dependency_overrides[get_tenant_db] = override_db
        main.app.dependency_overrides[get_registry_db] = override_db

    def tearDown(self):
        test_app.dependency_overrides.clear()
        main.app.dependency_overrides.clear()

    # ==========================================================================
    # 1. TENANT BOUNDARY SECURITY TESTS
    # ==========================================================================

    def test_cross_organization_firewall_denial(self):
        """Actor in Org 1 must be strictly blocked from mutating or accessing record in Org 2."""
        # Create record belonging to Org 2 (Company 3)
        rmp_org2 = models.RawMaterialPurchase(
            id=101,
            company_id=3,
            product_id=2,
            quantity_primary=20.0,
            cost=2000.0
        )
        self.db.add(rmp_org2)
        self.db.commit()

        # Actor from Org 1 (Company 1)
        actor_org1 = MockCurrentUser(user_id=11, username="user_comp1", company_id=1, organization_id=1, role="User")

        # Direct domain service validation
        with self.assertRaises(TenantScopeViolation):
            TenantGuard.validate_record_access(self.db, actor_org1, rmp_org2)

    def test_company_scope_sister_company_isolation(self):
        """Ordinary company-scoped user in Company 1 cannot access Sister Company 2 without grant."""
        rmp_comp2 = models.RawMaterialPurchase(
            id=102,
            company_id=2,
            product_id=1,
            quantity_primary=15.0,
            cost=1500.0
        )
        self.db.add(rmp_comp2)
        self.db.commit()

        actor_comp1 = MockCurrentUser(user_id=11, username="user_comp1", company_id=1, organization_id=1, role="User")

        with self.assertRaises(TenantScopeViolation):
            TenantGuard.validate_record_access(self.db, actor_comp1, rmp_comp2)

    def test_organisation_admin_access_sister_company(self):
        """Organisation-scoped admin in Org 1 CAN access sister companies within Org 1."""
        rmp_comp2 = self.db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == 102).first()
        org_admin = MockCurrentUser(user_id=12, username="org_admin", company_id=1, organization_id=1, role="OrgAdmin")

        allowed = TenantGuard.validate_record_access(self.db, org_admin, rmp_comp2)
        self.assertTrue(allowed)

    def test_system_admin_universal_access(self):
        """Global System SuperAdmin has universal access across all organizations."""
        rmp_org2 = self.db.query(models.RawMaterialPurchase).filter(models.RawMaterialPurchase.id == 101).first()
        super_admin = MockCurrentUser(user_id=1, username="admin", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True)

        allowed = TenantGuard.validate_record_access(self.db, super_admin, rmp_org2)
        self.assertTrue(allowed)

    # ==========================================================================
    # 2. VERIFICATION & UNIVERSAL RECORD LOCKING TESTS
    # ==========================================================================

    def test_unverified_draft_is_editable(self):
        """Draft (unverified) record can be mutated without an unlock grant."""
        rmp = models.RawMaterialPurchase(
            id=201,
            company_id=1,
            product_id=1,
            quantity_primary=10.0,
            cost=1000.0
        )
        self.db.add(rmp)
        self.db.commit()

        actor = MockCurrentUser(user_id=20, username="editor", company_id=1, organization_id=1)
        st = VerificationLockGuard.check_mutation_allowed(self.db, actor, "raw_material_purchases", 201)
        self.assertEqual(st.verification_status, VerificationStatus.UNVERIFIED)
        self.assertEqual(st.lock_status, LockStatus.UNLOCKED)

    def test_sealed_record_mutation_rejection(self):
        """Verified & Sealed record rejects edit and delete mutations (HTTP 423)."""
        rmp = models.RawMaterialPurchase(
            id=202,
            company_id=1,
            product_id=1,
            quantity_primary=25.0,
            cost=2500.0
        )
        self.db.add(rmp)
        self.db.commit()

        # Seal the record
        governance_registry.set_state(
            "raw_material_purchases", 202,
            verif=VerificationStatus.VERIFIED,
            lock=LockStatus.SEALED
        )

        actor = MockCurrentUser(user_id=20, username="editor", company_id=1, organization_id=1)

        # Edit must be rejected
        with self.assertRaises(Exception) as ctx:
            VerificationLockGuard.check_mutation_allowed(self.db, actor, "raw_material_purchases", 202)
        self.assertEqual(ctx.exception.status_code, 423)

        # Delete must be rejected
        with self.assertRaises(Exception) as ctx:
            VerificationLockGuard.check_mutation_allowed(self.db, actor, "raw_material_purchases", 202, is_delete=True)
        self.assertEqual(ctx.exception.status_code, 423)

    def test_expired_unlock_grant_returns_to_sealed(self):
        """An expired unlock grant automatically returns record to SEALED and rejects edit."""
        rmp_id = 203
        governance_registry.set_state(
            "raw_material_purchases", rmp_id,
            verif=VerificationStatus.VERIFIED,
            lock=LockStatus.UNLOCKED
        )
        # Create an expired grant
        grant = governance_registry.create_unlock_grant(
            "raw_material_purchases", rmp_id, user_id=20, reason="Price correction", duration_minutes=-10
        )
        governance_registry.approve_unlock_grant(grant["id"], approver_id=99)
        # Manually backdate expires_at
        governance_registry._unlock_grants[grant["id"]]["expires_at"] = datetime.utcnow() - timedelta(minutes=5)

        actor = MockCurrentUser(user_id=20, username="editor", company_id=1, organization_id=1)
        with self.assertRaises(Exception) as ctx:
            VerificationLockGuard.check_mutation_allowed(self.db, actor, "raw_material_purchases", rmp_id)
        self.assertEqual(ctx.exception.status_code, 423)
        st = governance_registry.get_or_create_state("raw_material_purchases", rmp_id)
        self.assertEqual(st.lock_status, LockStatus.SEALED)

    def test_edit_under_valid_unlock_invalidates_verification(self):
        """Editing under a valid approved unlock grant automatically invalidates prior verification."""
        rmp_id = 204
        governance_registry.set_state(
            "raw_material_purchases", rmp_id,
            verif=VerificationStatus.VERIFIED,
            lock=LockStatus.SEALED
        )
        # Create and approve unlock grant
        grant = governance_registry.create_unlock_grant(
            "raw_material_purchases", rmp_id, user_id=20, reason="Weight calibration", duration_minutes=30
        )
        governance_registry.approve_unlock_grant(grant["id"], approver_id=99)

        actor = MockCurrentUser(user_id=20, username="editor", company_id=1, organization_id=1)

        # Mutation check should pass
        st = VerificationLockGuard.check_mutation_allowed(self.db, actor, "raw_material_purchases", rmp_id)
        self.assertEqual(st.lock_status, LockStatus.UNLOCKED)

        # Apply post-mutation transition (edit completed)
        v, l = VerificationLockGuard.apply_post_mutation_transition("raw_material_purchases", rmp_id)
        self.assertEqual(v, VerificationStatus.UNVERIFIED)
        self.assertEqual(l, LockStatus.SEALED)
        # Unlock grant must now be CONSUMED
        self.assertEqual(governance_registry._unlock_grants[grant["id"]]["status"], "CONSUMED")

    def test_reconciled_record_cannot_be_modified(self):
        """Daily reconciled or closed-period records cannot be edited even with an unlock grant."""
        rmp_id = 205
        governance_registry.set_state(
            "raw_material_purchases", rmp_id,
            verif=VerificationStatus.VERIFIED,
            lock=LockStatus.UNLOCKED,
            reconc=ReconciliationStatus.DAILY_RECONCILED
        )
        actor = MockCurrentUser(user_id=20, username="editor", company_id=1, organization_id=1)
        with self.assertRaises(Exception) as ctx:
            VerificationLockGuard.check_mutation_allowed(self.db, actor, "raw_material_purchases", rmp_id)
        self.assertEqual(ctx.exception.status_code, 403)

    # ==========================================================================
    # 3. SEPARATION OF DUTIES (SoD) POLICY TESTS
    # ==========================================================================

    def test_proposer_self_approval_prohibited(self):
        """Proposer/Creator cannot approve their own financial amendment or unlock request."""
        # Test direct SoD policy
        with self.assertRaises(SoDViolationException):
            SoDGuard.validate_financial_sod(
                amount=5000.0,
                proposer_id=10,
                approver_id=10  # Self-approval!
            )

    def test_tier1_amendment_distinct_identities(self):
        """Tier 1 amendment (amount <= 10,000) succeeds with 2 distinct actors."""
        # Proposer 10, Approver 20
        SoDGuard.validate_financial_sod(
            amount=8500.0,
            proposer_id=10,
            approver_id=20
        )  # No exception raised

    def test_tier2_amendment_requires_three_distinct_identities(self):
        """Tier 2 amendment (amount > 10,000) requires Proposer != Reviewer != Approver."""
        # Attempt Tier 2 without Reviewer -> FAILS
        with self.assertRaises(SoDViolationException):
            SoDGuard.validate_financial_sod(
                amount=45000.0,
                proposer_id=10,
                reviewer_id=None,
                approver_id=20
            )

        # Attempt Tier 2 where Reviewer == Proposer -> FAILS
        with self.assertRaises(SoDViolationException):
            SoDGuard.validate_financial_sod(
                amount=45000.0,
                proposer_id=10,
                reviewer_id=10,
                approver_id=20
            )

        # Attempt Tier 2 where Reviewer == Approver -> FAILS
        with self.assertRaises(SoDViolationException):
            SoDGuard.validate_financial_sod(
                amount=45000.0,
                proposer_id=10,
                reviewer_id=20,
                approver_id=20
            )

        # Valid Tier 2 with 3 distinct identities -> SUCCEEDS
        SoDGuard.validate_financial_sod(
            amount=45000.0,
            proposer_id=10,
            reviewer_id=20,
            approver_id=30
        )

    def test_reversal_posting_separation_of_duties(self):
        """Reversal poster cannot be the creator or approver of the original transaction."""
        # Creator attempts reversal -> FAILS
        with self.assertRaises(SoDViolationException):
            SoDGuard.validate_financial_sod(
                amount=12000.0,
                proposer_id=10,
                reviewer_id=25,
                approver_id=20,
                reversal_poster_id=10
            )

        # Approver attempts reversal -> FAILS
        with self.assertRaises(SoDViolationException):
            SoDGuard.validate_financial_sod(
                amount=12000.0,
                proposer_id=10,
                reviewer_id=25,
                approver_id=20,
                reversal_poster_id=20
            )

        # Distinct third party executes reversal -> SUCCEEDS
        SoDGuard.validate_financial_sod(
            amount=12000.0,
            proposer_id=10,
            reviewer_id=25,
            approver_id=20,
            reversal_poster_id=30
        )

    # ==========================================================================
    # 4. BUSINESS MUTATION AUDIT INTEGRATION TESTS (ATOMIC RFC 8785)
    # ==========================================================================

    def test_atomic_audit_hook_creation(self):
        """Verifies that GovernanceAuditHook writes deterministic canonical RFC 8785 envelope."""
        actor = MockCurrentUser(user_id=15, username="accountant", company_id=1, organization_id=1)
        before_data = {"quantity": Decimal("100.00"), "cost": Decimal("5000.00")}
        after_data = {"quantity": Decimal("120.00"), "cost": Decimal("6000.00")}

        audit_entry = GovernanceAuditHook.record_audit(
            db=self.db,
            actor=actor,
            action="UPDATE",
            entity_type="raw_material_purchases",
            entity_id=301,
            company_id=1,
            organisation_id=1,
            before_state=before_data,
            after_state=after_data
        )
        self.db.commit()

        # Verify persisted entry in database
        persisted = self.db.query(models.AuditLog).filter(models.AuditLog.id == audit_entry.id).first()
        self.assertIsNotNone(persisted)
        self.assertEqual(persisted.action, "UPDATE")
        self.assertEqual(persisted.entity_type, "raw_material_purchases")
        self.assertEqual(persisted.entity_id, "301")
        self.assertIn("diff_hash", persisted.details or "")

    def test_atomic_audit_rollback_on_transaction_failure(self):
        """If a business transaction rolls back, the audit record must roll back atomically."""
        actor = MockCurrentUser(user_id=15, username="accountant", company_id=1, organization_id=1)
        
        # Start a transaction
        GovernanceAuditHook.record_audit(
            db=self.db,
            actor=actor,
            action="FAILED_TX",
            entity_type="raw_material_purchases",
            entity_id=9999,
            company_id=1
        )
        # Roll back transaction
        self.db.rollback()

        # Audit record must not exist
        persisted = self.db.query(models.AuditLog).filter(models.AuditLog.action == "FAILED_TX").first()
        self.assertIsNone(persisted)

    # ==========================================================================
    # 5. IDEMPOTENCY PROTOCOL INTEGRATION TESTS
    # ==========================================================================

    def test_idempotency_caching_and_replay(self):
        """Replaying identical request with same key returns cached response."""
        key = "idemp-uuid-101"
        user_id = 42
        payload = {"item": "yarn", "qty": 10}

        # First check reserves key
        cached = IdempotencyGuard.check_or_reserve(key, user_id, payload)
        self.assertIsNone(cached)

        # Mark completed
        IdempotencyGuard.record_completed(key, user_id, 201, {"id": 1, "status": "created"})

        # Second identical request returns cached result
        code, body = IdempotencyGuard.check_or_reserve(key, user_id, payload)
        self.assertEqual(code, 201)
        self.assertEqual(body["id"], 1)

    def test_idempotency_mismatched_payload_rejection(self):
        """Reusing key with different request payload raises HTTP 422."""
        key = "idemp-uuid-102"
        user_id = 42
        payload1 = {"item": "yarn", "qty": 10}
        payload2 = {"item": "yarn", "qty": 20}  # Changed quantity

        IdempotencyGuard.check_or_reserve(key, user_id, payload1)
        IdempotencyGuard.record_completed(key, user_id, 201, {"id": 2})

        with self.assertRaises(Exception) as ctx:
            IdempotencyGuard.check_or_reserve(key, user_id, payload2)
        self.assertEqual(ctx.exception.status_code, 422)

    def test_idempotency_concurrent_processing_rejection(self):
        """Concurrent request with same key while first is processing raises HTTP 409."""
        key = "idemp-uuid-103"
        user_id = 42
        payload = {"item": "dyes", "qty": 5}

        # First request in progress
        IdempotencyGuard.check_or_reserve(key, user_id, payload)

        # Second request arrives before first finishes
        with self.assertRaises(Exception) as ctx:
            IdempotencyGuard.check_or_reserve(key, user_id, payload)
        self.assertEqual(ctx.exception.status_code, 409)


    # ==========================================================================
    # 6. FASTAPI ENDPOINT HTTP INTEGRATION TESTS
    # ==========================================================================

    def test_http_endpoint_governance_lifecycle_flow(self):
        """
        Tests complete HTTP lifecycle:
        1. Create purchase
        2. Verify purchase via /governance/verify (record is now SEALED)
        3. Attempt PUT /inventory/raw_materials/{id} -> rejected with 423
        4. Request unlock via /governance/unlock/request -> PENDING
        5. Proposer tries to approve own unlock -> rejected with 403 (SoD)
        6. Independent approver approves unlock -> ACTIVE
        7. PUT /inventory/raw_materials/{id} under unlock -> succeeds
        8. Record verification is invalidated (returned to UNVERIFIED)
        """
        client = TestClient(test_app)

        # 1. Create a draft purchase in DB
        rmp = models.RawMaterialPurchase(
            id=501,
            company_id=1,
            product_id=1,
            quantity_primary=50.0,
            cost=5000.0
        )
        self.db.add(rmp)
        self.db.commit()

        # Dependencies override for user auth
        test_app.dependency_overrides[auth.get_current_company_id] = lambda: 1
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=10, username="proposer", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )

        # Check initial governance status via GET /governance/status/raw_material_purchases/501
        res = client.get("/governance/status/raw_material_purchases/501")
        self.assertEqual(res.status_code, 200)
        self.assertEqual(res.json()["verification_status"], "UNVERIFIED")
        self.assertFalse(res.json()["is_sealed"])

        # 2. Verify record via POST /governance/verify
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=99, username="verifier", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        res_verif = client.post("/governance/verify/raw_material_purchases/501")
        self.assertEqual(res_verif.status_code, 200)
        self.assertEqual(res_verif.json()["verification_status"], "VERIFIED")
        self.assertEqual(res_verif.json()["lock_status"], "SEALED")

        # 3. Attempt direct update on sealed record -> MUST FAIL 423
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=10, username="editor", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        res_edit = client.put(
            "/inventory/raw_materials/501",
            json={"quantity_primary": 55.0, "cost": 5500.0}
        )
        self.assertEqual(res_edit.status_code, 423)

        # 4. Request unlock
        req_res = client.post(
            "/governance/unlock/request",
            json={"entity_type": "raw_material_purchases", "entity_id": 501, "reason": "Weight recalculation"}
        )
        self.assertEqual(req_res.status_code, 200)
        grant_id = req_res.json()["grant_id"]

        # 5. Proposer tries to self-approve unlock -> MUST FAIL 403 (SoD)
        approve_self = client.post("/governance/unlock/approve", json={"grant_id": grant_id})
        self.assertEqual(approve_self.status_code, 403)

        # 6. Independent supervisor approves unlock -> SUCCEEDS
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=88, username="supervisor", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        approve_valid = client.post("/governance/unlock/approve", json={"grant_id": grant_id})
        self.assertEqual(approve_valid.status_code, 200)

        # 7. Edit now succeeds under approved unlock
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=10, username="editor", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        res_edit_unlocked = client.put(
            "/inventory/raw_materials/501",
            json={"quantity_primary": 55.0, "cost": 5500.0}
        )
        self.assertEqual(res_edit_unlocked.status_code, 200)

        # 8. Check that verification was invalidated automatically
        st_check = client.get("/governance/status/raw_material_purchases/501").json()
        self.assertEqual(st_check["verification_status"], "UNVERIFIED")
        self.assertTrue(st_check["is_sealed"])

    def test_http_financial_amendment_tier2_sod_flow(self):
        """
        Tests Tier 2 financial amendment SoD via HTTP:
        1. Proposer submits amendment > 10k
        2. Proposer attempts to self-approve -> rejected 403
        3. Approver attempts to approve without independent review -> rejected 403
        4. Independent reviewer submits review -> 200
        5. Approver approves -> 200
        """
        client = TestClient(test_app)

        test_app.dependency_overrides[auth.get_current_company_id] = lambda: 1
        # Proposer user 10
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=10, username="proposer", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )

        res_prop = client.post(
            "/governance/amendments/propose",
            json={
                "entity_type": "transactions",
                "entity_id": 901,
                "proposed_changes": {"amount": 25000.0},
                "reason": "Voucher correction",
                "amount": 25000.0  # Tier 2 > 10,000
            }
        )
        self.assertEqual(res_prop.status_code, 200)
        amd_id = res_prop.json()["amendment_id"]

        # Proposer self-approval -> 403
        self_app = client.post("/governance/amendments/approve", json={"amendment_id": amd_id})
        self.assertEqual(self_app.status_code, 403)

        # Approver attempts approval without review -> 403
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=30, username="director", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        no_rev_app = client.post("/governance/amendments/approve", json={"amendment_id": amd_id})
        self.assertEqual(no_rev_app.status_code, 403)

        # Independent reviewer submits review
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=20, username="reviewer", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        rev_res = client.post("/governance/amendments/review", json={"amendment_id": amd_id, "comments": "Audited"})
        self.assertEqual(rev_res.status_code, 200)

        # Approver approves with 3 distinct identities -> 200
        test_app.dependency_overrides[auth.get_current_user] = lambda: MockCurrentUser(
            user_id=30, username="director", company_id=1, organization_id=1, role="SuperAdmin", is_global_admin=True
        )
        final_app = client.post("/governance/amendments/approve", json={"amendment_id": amd_id})
        self.assertEqual(final_app.status_code, 200)
        self.assertEqual(final_app.json()["status"], "APPROVED")


if __name__ == '__main__':
    unittest.main()
