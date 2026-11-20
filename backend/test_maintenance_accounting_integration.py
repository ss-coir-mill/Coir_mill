"""
Automated Test Suite for Asset Maintenance Accounting Integration & Payment Status Fix
Verifies:
1. Zero payment always displays UNPAID (Fixes bug where 0 payment was PARTIALLY PAID)
2. Partial payment displays PARTIALLY PAID
3. Full settlement displays FULLY PAID
4. Advance payment displays ADVANCE PAID
5. Overpayment displays OVERPAID
6. Sequential 1 -> N multi-payment vouchers (Decision 20)
7. Multi-account payments (Cash, Bank) with accurate balance deductions
8. Unsettled/unconfirmed payments ignored in totals
9. Refund payment reduces paid total and credits account
10. Idempotent ledger synchronization (no duplicate transactions)
11. Case-insensitive payment status filtering
12. Decimal precision safety (no floating point epsilon errors)
"""

import sys
import os
import unittest
from datetime import datetime

# Add backend directory to sys.path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import database
import models
from models_assets import (
    UniversalAsset,
    AssetType,
    AssetMaintenanceRecord,
    AssetMaintenanceParticular,
    AssetMaintenancePayment,
)
from routers.asset_maintenance_router import (
    _recalculate_maintenance_financials,
    _sync_voucher_to_ledger,
    _recalculate_account_balance,
)


class TestAssetMaintenanceAccountingIntegration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.db = database.SessionLocal()
        cls.company_id = 99999  # Isolated test company

        # Ensure test company exists
        comp = cls.db.query(models.Company).filter(models.Company.id == cls.company_id).first()
        if not comp:
            comp = models.Company(id=cls.company_id, name="Test Asset Accounting Corp", is_active=True)
            cls.db.add(comp)
            cls.db.commit()

        # Clean any leftovers from previous aborted test runs
        cls.db.query(models.Transaction).filter(models.Transaction.company_id == cls.company_id).delete()
        cls.db.query(AssetMaintenancePayment).filter(AssetMaintenancePayment.company_id == cls.company_id).delete()
        maint_ids = [m.id for m in cls.db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.company_id == cls.company_id).all()]
        if maint_ids:
            cls.db.query(AssetMaintenanceParticular).filter(AssetMaintenanceParticular.maintenance_id.in_(maint_ids)).delete(synchronize_session=False)
        cls.db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.company_id == cls.company_id).delete()
        cls.db.commit()

        # Create or fetch test asset
        asset = cls.db.query(UniversalAsset).filter(
            UniversalAsset.company_id == cls.company_id,
            UniversalAsset.asset_code == "TEST-AC-001"
        ).first()
        if not asset:
            atype = cls.db.query(AssetType).filter(AssetType.company_id == cls.company_id).first()
            if not atype:
                atype = AssetType(
                    company_id=cls.company_id,
                    name="Test Machinery",
                    code="TEST_MACHINERY",
                    category="Plant Machinery"
                )
                cls.db.add(atype)
                cls.db.flush()
            asset = UniversalAsset(
                company_id=cls.company_id,
                asset_code="TEST-AC-001",
                name="Fibre Extractor Test Unit",
                asset_type_id=atype.id,
                status="Active"
            )
            cls.db.add(asset)
            cls.db.commit()
            cls.db.refresh(asset)
        cls.test_asset = asset

        # Setup test accounts
        cls._setup_account("Test Cash Account", "Cash", 10000.0)
        cls._setup_account("Test Bank Account", "Bank", 50000.0)

    @classmethod
    def tearDownClass(cls):
        try:
            cls.db.query(models.Transaction).filter(models.Transaction.company_id == cls.company_id).delete()
            cls.db.query(AssetMaintenancePayment).filter(AssetMaintenancePayment.company_id == cls.company_id).delete()
            maint_ids = [m.id for m in cls.db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.company_id == cls.company_id).all()]
            if maint_ids:
                cls.db.query(AssetMaintenanceParticular).filter(AssetMaintenanceParticular.maintenance_id.in_(maint_ids)).delete(synchronize_session=False)
            cls.db.query(AssetMaintenanceRecord).filter(AssetMaintenanceRecord.company_id == cls.company_id).delete()
            cls.db.query(UniversalAsset).filter(UniversalAsset.company_id == cls.company_id).delete()
            cls.db.query(AssetType).filter(AssetType.company_id == cls.company_id).delete()
            cls.db.query(models.Account).filter(models.Account.company_id == cls.company_id).delete()
            cls.db.query(models.Company).filter(models.Company.id == cls.company_id).delete()
            cls.db.commit()
        except Exception as e:
            cls.db.rollback()
            print(f"Cleanup error: {e}")
        finally:
            cls.db.close()

    def setUp(self):
        self.db.rollback()

    @classmethod
    def _setup_account(cls, name, acc_type, opening_bal):
        acc = cls.db.query(models.Account).filter(
            models.Account.company_id == cls.company_id,
            models.Account.name == name
        ).first()
        if not acc:
            acc = models.Account(
                company_id=cls.company_id,
                name=name,
                type=acc_type,
                opening_balance=opening_bal,
                current_balance=opening_bal,
                active=1
            )
            cls.db.add(acc)
            cls.db.commit()
        else:
            acc.opening_balance = opening_bal
            acc.current_balance = opening_bal
            cls.db.commit()

    def test_01_zero_payment_displays_unpaid(self):
        """Rule 1: Total Paid = 0 MUST ALWAYS display UNPAID (Fixes bug where 0 payment was PARTIALLY PAID)."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-01-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Periodic Service",
            maintenance_date=datetime.utcnow(),
            total_cost=2500.0,
            total_paid=0.0,
            total_outstanding=2500.0,
            payment_status="Pending"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Labour",
            item_description="General inspection & servicing",
            quantity=1.0,
            unit_price=2500.0,
            amount=2500.0
        )
        self.db.add(part)
        self.db.flush()

        # Recalculate with no payment vouchers
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "UNPAID", "Zero payment with expense MUST result in UNPAID status")
        self.assertEqual(maint.total_paid, 0.0)
        self.assertEqual(maint.total_outstanding, 2500.0)

        # Check ledger: no transactions should be created
        tx_count = self.db.query(models.Transaction).filter(
            models.Transaction.company_id == self.company_id,
            models.Transaction.related_record_id == maint.id
        ).count()
        self.assertEqual(tx_count, 0, "No transactions should exist for unpaid maintenance")

    def test_02_partial_payment_and_ledger_debit(self):
        """Rule 2: Total Paid > 0 and < Total Cost MUST display PARTIALLY PAID and debit account."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-02-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Breakdown",
            maintenance_date=datetime.utcnow(),
            total_cost=5000.0,
            total_paid=0.0,
            total_outstanding=5000.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Spare Part",
            item_description="Motor rewinding",
            quantity=1.0,
            unit_price=5000.0,
            amount=5000.0
        )
        self.db.add(part)
        self.db.flush()

        # Record a partial payment of 2000 from Cash
        acc_name = "Test Cash Account"
        initial_acc = self.db.query(models.Account).filter(
            models.Account.company_id == self.company_id,
            models.Account.name == acc_name
        ).first()
        start_bal = initial_acc.current_balance

        v_num = f"V-{maint.maintenance_code}-P1"
        voucher = AssetMaintenancePayment(
            voucher_number=v_num,
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="Cash",
            payment_account=acc_name,
            amount=2000.0,
            reference_number="CASH-REC-101",
            notes="First installment",
            is_settled=True
        )
        self.db.add(voucher)
        self.db.flush()

        _sync_voucher_to_ledger(self.db, self.company_id, maint, voucher, self.test_asset)
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "PARTIALLY PAID")
        self.assertEqual(maint.total_paid, 2000.0)
        self.assertEqual(maint.total_outstanding, 3000.0)

        # Verify Central Ledger transaction
        tx = self.db.query(models.Transaction).filter(
            models.Transaction.company_id == self.company_id,
            models.Transaction.source_module == "ASSET_MAINTENANCE",
            models.Transaction.source_record_id == voucher.id
        ).first()
        self.assertIsNotNone(tx, "Central Daily Ledger transaction must be automatically created")
        self.assertEqual(tx.txn_type, "Debit")
        self.assertEqual(tx.amount, 2000.0)
        self.assertEqual(tx.payment_account, acc_name)
        self.assertEqual(tx.module, "Asset")

        # Verify Account Balance deduction
        acc = self.db.query(models.Account).filter(
            models.Account.company_id == self.company_id,
            models.Account.name == acc_name
        ).first()
        self.assertEqual(acc.current_balance, round(start_bal - 2000.0, 2))

    def test_03_full_payment_settlement(self):
        """Rule 3: Total Paid == Total Cost MUST display FULLY PAID."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-03-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Preventive",
            maintenance_date=datetime.utcnow(),
            total_cost=1500.0,
            total_paid=0.0,
            total_outstanding=1500.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Lubricant/Oil",
            item_description="Hydraulic Oil Change",
            quantity=1.0,
            unit_price=1500.0,
            amount=1500.0
        )
        self.db.add(part)
        self.db.flush()

        voucher = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-F1",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Final Settlement",
            payment_mode="Bank Transfer",
            payment_account="Test Bank Account",
            amount=1500.0,
            reference_number="IMPS-90234",
            is_settled=True
        )
        self.db.add(voucher)
        self.db.flush()

        _sync_voucher_to_ledger(self.db, self.company_id, maint, voucher, self.test_asset)
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "FULLY PAID")
        self.assertEqual(maint.total_paid, 1500.0)
        self.assertEqual(maint.total_outstanding, 0.0)

    def test_04_advance_payment_zero_cost(self):
        """Rule 4: Total Paid > 0 when Total Cost == 0 MUST display ADVANCE PAID."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-04-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Overhaul",
            maintenance_date=datetime.utcnow(),
            total_cost=0.0,
            total_paid=0.0,
            total_outstanding=0.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        voucher = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-ADV",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Advance",
            payment_mode="Bank Transfer",
            payment_account="Test Bank Account",
            amount=1000.0,
            is_settled=True
        )
        self.db.add(voucher)
        self.db.flush()

        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "ADVANCE PAID")
        self.assertEqual(maint.total_paid, 1000.0)

    def test_05_overpayment(self):
        """Rule 5: Total Paid > Total Cost (> 0) MUST display OVERPAID."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-05-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Periodic Service",
            maintenance_date=datetime.utcnow(),
            total_cost=800.0,
            total_paid=0.0,
            total_outstanding=800.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Labour",
            item_description="Minor tune up",
            quantity=1.0,
            unit_price=800.0,
            amount=800.0
        )
        self.db.add(part)
        self.db.flush()

        voucher = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-O1",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="Cash",
            payment_account="Test Cash Account",
            amount=1000.0,
            is_settled=True
        )
        self.db.add(voucher)
        self.db.flush()

        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "OVERPAID")
        self.assertEqual(maint.total_paid, 1000.0)
        self.assertEqual(maint.total_outstanding, 0.0)

    def test_06_sequential_multi_payments(self):
        """Rule 6: 1 -> N Multi-payment vouchers transition from UNPAID -> PARTIALLY PAID -> FULLY PAID."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-06-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Overhaul",
            maintenance_date=datetime.utcnow(),
            total_cost=6000.0,
            total_paid=0.0,
            total_outstanding=6000.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Spare Part",
            item_description="Major engine replacement",
            quantity=1.0,
            unit_price=6000.0,
            amount=6000.0
        )
        self.db.add(part)
        self.db.flush()

        # Payment 1: 2000.00
        v1 = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-SEQ-1",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="Cash",
            payment_account="Test Cash Account",
            amount=2000.0,
            is_settled=True
        )
        self.db.add(v1)
        self.db.flush()
        _sync_voucher_to_ledger(self.db, self.company_id, maint, v1, self.test_asset)
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "PARTIALLY PAID")
        self.assertEqual(maint.total_paid, 2000.0)
        self.assertEqual(maint.total_outstanding, 4000.0)

        # Payment 2: 4000.00
        v2 = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-SEQ-2",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Final Settlement",
            payment_mode="Bank Transfer",
            payment_account="Test Bank Account",
            amount=4000.0,
            is_settled=True
        )
        self.db.add(v2)
        self.db.flush()
        _sync_voucher_to_ledger(self.db, self.company_id, maint, v2, self.test_asset)
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "FULLY PAID")
        self.assertEqual(maint.total_paid, 6000.0)
        self.assertEqual(maint.total_outstanding, 0.0)

        # Both vouchers must exist in ledger
        tx_count = self.db.query(models.Transaction).filter(
            models.Transaction.company_id == self.company_id,
            models.Transaction.related_record_id == maint.id
        ).count()
        self.assertEqual(tx_count, 2, "Both payment vouchers must have separate Daily Ledger entries")

    def test_07_unsettled_payments_ignored(self):
        """Rule 8: Failed or unsettled vouchers (is_settled=False) must NOT count towards paid total."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-07-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Breakdown",
            maintenance_date=datetime.utcnow(),
            total_cost=3000.0,
            total_paid=0.0,
            total_outstanding=3000.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Spare Part",
            item_description="Belt replacement",
            quantity=1.0,
            unit_price=3000.0,
            amount=3000.0
        )
        self.db.add(part)
        self.db.flush()

        # Unsettled voucher
        v_unsettled = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-UNSETTLED",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="Bank Transfer",
            payment_account="Test Bank Account",
            amount=2000.0,
            is_settled=False  # Not settled / pending bank confirmation
        )
        self.db.add(v_unsettled)
        self.db.flush()

        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.payment_status, "UNPAID", "Unsettled payments must not make status Partially Paid")
        self.assertEqual(maint.total_paid, 0.0)
        self.assertEqual(maint.total_outstanding, 3000.0)

    def test_08_refund_voucher_handling(self):
        """Rule 9: Refund vouchers reduce total_paid and credit the account in Daily Ledger."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-08-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Preventive",
            maintenance_date=datetime.utcnow(),
            total_cost=2000.0,
            total_paid=0.0,
            total_outstanding=2000.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        part = AssetMaintenanceParticular(
            maintenance_id=maint.id,
            particular_type="Labour",
            item_description="Preventive service",
            quantity=1.0,
            unit_price=2000.0,
            amount=2000.0
        )
        self.db.add(part)
        self.db.flush()

        # Initial payment of 2000
        v_pay = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-P1",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Final Settlement",
            payment_mode="Cash",
            payment_account="Test Cash Account",
            amount=2000.0,
            is_settled=True
        )
        self.db.add(v_pay)
        self.db.flush()
        _sync_voucher_to_ledger(self.db, self.company_id, maint, v_pay, self.test_asset)

        # Refund of 500
        v_ref = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-REF",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Refund",
            payment_mode="Cash",
            payment_account="Test Cash Account",
            amount=500.0,
            is_settled=True
        )
        self.db.add(v_ref)
        self.db.flush()
        tx_ref = _sync_voucher_to_ledger(self.db, self.company_id, maint, v_ref, self.test_asset)
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(tx_ref.txn_type, "Credit", "Refund must be recorded as Credit in Daily Ledger")
        self.assertEqual(maint.total_paid, 1500.0)
        self.assertEqual(maint.total_outstanding, 500.0)
        self.assertEqual(maint.payment_status, "PARTIALLY PAID")

    def test_09_idempotency_prevents_duplicate_transactions(self):
        """Rule 10: Repeated ledger synchronization of the same voucher must NOT create duplicate transactions."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-09-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Breakdown",
            maintenance_date=datetime.utcnow(),
            total_cost=1000.0,
            total_paid=0.0,
            total_outstanding=1000.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        voucher = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-IDEM",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Final Settlement",
            payment_mode="Bank Transfer",
            payment_account="Test Bank Account",
            amount=1000.0,
            is_settled=True
        )
        self.db.add(voucher)
        self.db.flush()

        tx1 = _sync_voucher_to_ledger(self.db, self.company_id, maint, voucher, self.test_asset)
        self.db.commit()

        # Re-sync same voucher
        tx2 = _sync_voucher_to_ledger(self.db, self.company_id, maint, voucher, self.test_asset)
        self.db.commit()

        self.assertEqual(tx1.id, tx2.id, "Re-syncing the same voucher must update existing transaction without creating duplicate")

        total_tx = self.db.query(models.Transaction).filter(
            models.Transaction.company_id == self.company_id,
            models.Transaction.source_module == "ASSET_MAINTENANCE",
            models.Transaction.source_record_id == voucher.id
        ).count()
        self.assertEqual(total_tx, 1, "Exactly one transaction must exist for this voucher")

    def test_10_decimal_rounding_safety(self):
        """Rule 12: Precision test - fractional paise (100.55 + 200.45) correctly settles 301.00."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-10-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Periodic Service",
            maintenance_date=datetime.utcnow(),
            total_cost=301.0,
            total_paid=0.0,
            total_outstanding=301.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        v1 = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-DEC1",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="Cash",
            payment_account="Test Cash Account",
            amount=100.55,
            is_settled=True
        )
        v2 = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-DEC2",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="Cash",
            payment_account="Test Cash Account",
            amount=200.45,
            is_settled=True
        )
        self.db.add(v1)
        self.db.add(v2)
        self.db.flush()

        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(maint.total_paid, 301.0)
        self.assertEqual(maint.total_outstanding, 0.0)
        self.assertEqual(maint.payment_status, "FULLY PAID", "100.55 + 200.45 must settle 301.00 as FULLY PAID")

    def test_11_case_insensitive_filter(self):
        """Rule 11: Case-insensitive payment status filtering matching UNPAID, unpaid, FULLY PAID."""
        from sqlalchemy import func
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-11-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Periodic Service",
            maintenance_date=datetime.utcnow(),
            total_cost=500.0,
            total_paid=0.0,
            total_outstanding=500.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.commit()

        # Query with lowercase "unpaid"
        found_lower = self.db.query(AssetMaintenanceRecord).filter(
            AssetMaintenanceRecord.company_id == self.company_id,
            func.lower(AssetMaintenanceRecord.payment_status) == "unpaid".strip().lower()
        ).all()
        codes = [m.maintenance_code for m in found_lower]
        self.assertIn(maint.maintenance_code, codes, "Filter by 'unpaid' must match record with 'UNPAID'")

        # Query with uppercase "UNPAID"
        found_upper = self.db.query(AssetMaintenanceRecord).filter(
            AssetMaintenanceRecord.company_id == self.company_id,
            func.lower(AssetMaintenanceRecord.payment_status) == "UNPAID".strip().lower()
        ).all()
        codes_upper = [m.maintenance_code for m in found_upper]
        self.assertIn(maint.maintenance_code, codes_upper, "Filter by 'UNPAID' must match record with 'UNPAID'")

    def test_12_dynamic_mode_and_account_linkage(self):
        """Rule 12: Payment Mode lookup and Account balance linkage integrity."""
        maint = AssetMaintenanceRecord(
            company_id=self.company_id,
            asset_id=self.test_asset.id,
            maintenance_code=f"MNT-TEST-12-{int(datetime.utcnow().timestamp())}",
            maintenance_type="Periodic Service",
            maintenance_date=datetime.utcnow(),
            total_cost=1500.0,
            total_paid=0.0,
            total_outstanding=1500.0,
            payment_status="UNPAID"
        )
        self.db.add(maint)
        self.db.flush()

        # Payment with UPI mode
        v = AssetMaintenancePayment(
            voucher_number=f"V-{maint.maintenance_code}-UPI",
            company_id=self.company_id,
            maintenance_id=maint.id,
            payment_date=datetime.utcnow(),
            payment_type="Part Payment",
            payment_mode="UPI",
            payment_account="Test Bank Account",
            amount=750.0,
            reference_number="UPI/REF/987654321",
            notes="GooglePay UPI payment",
            is_settled=True
        )
        self.db.add(v)
        self.db.flush()

        tx = _sync_voucher_to_ledger(self.db, self.company_id, maint, v, self.test_asset)
        _recalculate_maintenance_financials(maint, self.db)
        self.db.commit()

        self.assertEqual(v.payment_mode, "UPI")
        self.assertEqual(tx.payment_account, "Test Bank Account")
        self.assertEqual(tx.amount, 750.0)
        self.assertEqual(maint.payment_status, "PARTIALLY PAID")


if __name__ == "__main__":
    unittest.main()
