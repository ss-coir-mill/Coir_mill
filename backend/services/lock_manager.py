"""
Universal 6-Level Lock Acquisition Manager
SS Coir Account Manager - Phase 2 Concurrency & Deadlock Prevention
"""

import time
import random
from typing import List, Optional, Callable, Any, Dict
from sqlalchemy.orm import Session
from sqlalchemy import text
from sqlalchemy.exc import OperationalError


class LockOrderViolationException(Exception):
    """Raised when a lock acquisition violates the ascending DAG order."""
    pass


class DeadlockException(Exception):
    """Raised when maximum transaction retries under deadlock are exhausted."""
    pass


class LockManager:
    """
    Enforces the Universal 6-Level Lock Acquisition Hierarchy (DAG):
    Level 1: Target Business Entity (ORDER BY id ASC FOR UPDATE)
    Level 2: Record Verification Anchor (WHERE entity_type = :t AND entity_id = :id FOR UPDATE)
    Level 3: Governance Children (Unlock Grant / Amendment Request FOR UPDATE)
    Level 4: Payment Accounts (ORDER BY id ASC FOR UPDATE)
    Level 5: Daily Balance Summaries (ORDER BY account_id, date FOR UPDATE)
    Level 6: Audit Chain Head (WHERE tenant_key = :k AND chain_type = :c FOR UPDATE)

    Acquiring row locks strictly in ascending numerical order eliminates circular waits.
    """

    @staticmethod
    def acquire_level1_entity(db: Session, model_class: Any, entity_id: int) -> Optional[Any]:
        """Level 1 Lock: Single Target Business Entity."""
        return db.query(model_class).filter(model_class.id == entity_id).with_for_update().first()

    @staticmethod
    def acquire_level1_entities_sorted(db: Session, model_class: Any, entity_ids: List[int]) -> List[Any]:
        """Level 1 Lock (Multi-row): Primary keys sorted in ascending numerical order."""
        sorted_ids = sorted(list(set(entity_ids)))
        return db.query(model_class).filter(model_class.id.in_(sorted_ids)).order_by(model_class.id.asc()).with_for_update().all()

    @staticmethod
    def acquire_level2_verification(db: Session, verif_model: Any, entity_type: str, entity_id: int) -> Optional[Any]:
        """Level 2 Lock: Record Verification Anchor."""
        return db.query(verif_model).filter(
            verif_model.entity_type == entity_type,
            verif_model.entity_id == entity_id
        ).with_for_update().first()

    @staticmethod
    def acquire_level3_governance_child(db: Session, child_model: Any, child_id: int) -> Optional[Any]:
        """Level 3 Lock: Unlock Grant or Financial Amendment Request."""
        return db.query(child_model).filter(child_model.id == child_id).with_for_update().first()

    @staticmethod
    def acquire_level4_accounts_sorted(db: Session, account_model: Any, account_ids: List[int]) -> List[Any]:
        """Level 4 Lock: Dual-entry payment accounts sorted in ascending numerical order."""
        sorted_ids = sorted(list(set(account_ids)))
        return db.query(account_model).filter(account_model.id.in_(sorted_ids)).order_by(account_model.id.asc()).with_for_update().all()

    @staticmethod
    def acquire_level5_daily_balance(db: Session, balance_model: Any, account_id: int, closing_date: Any) -> Optional[Any]:
        """Level 5 Lock: Daily Balance Summary."""
        return db.query(balance_model).filter(
            balance_model.account_id == account_id,
            balance_model.closing_date == closing_date
        ).with_for_update().first()

    @staticmethod
    def acquire_level6_chain_head(db: Session, head_model: Any, tenant_key: str, chain_type: str) -> Optional[Any]:
        """Level 6 Lock: Audit Chain Serialization Head."""
        return db.query(head_model).filter(
            head_model.tenant_key == tenant_key,
            head_model.chain_type == chain_type
        ).with_for_update().first()

    @classmethod
    def validate_lock_order_sequence(cls, acquired_levels: List[int], requested_level: int) -> None:
        """
        Validates in-memory that requested lock level follows strict ascending order.
        No lower-level lock may be requested after a higher-level lock has been acquired.
        """
        if acquired_levels and requested_level < max(acquired_levels):
            raise LockOrderViolationException(
                f"Lock Order Inversion: Cannot acquire Level {requested_level} after Level {max(acquired_levels)}."
            )

    @staticmethod
    def execute_with_deadlock_retry(
        db: Session,
        operation: Callable[[Session], Any],
        max_retries: int = 3,
        base_backoff_ms: int = 50
    ) -> Any:
        """
        Executes a database operation with exponential jittered retry on MariaDB
        Error 1213 (Deadlock Victim) or Error 1205 (Lock Wait Timeout).
        Completely rolls back the session prior to retry.
        """
        attempt = 0
        while True:
            try:
                return operation(db)
            except OperationalError as e:
                orig_err = getattr(e, 'orig', None)
                err_code = orig_err.args[0] if orig_err and hasattr(orig_err, 'args') and len(orig_err.args) > 0 else 0
                
                # MariaDB / MySQL Error 1213 = Deadlock, Error 1205 = Lock wait timeout
                if err_code in (1213, 1205) and attempt < max_retries:
                    db.rollback()
                    attempt += 1
                    backoff = min(1000, (2 ** attempt) * base_backoff_ms) + random.randint(0, 25)
                    time.sleep(backoff / 1000.0)
                    continue
                db.rollback()
                raise DeadlockException(f"Transaction aborted after {attempt} retries: {str(e)}") from e
            except Exception:
                db.rollback()
                raise
