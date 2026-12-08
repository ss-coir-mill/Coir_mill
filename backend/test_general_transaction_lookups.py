"""
Unit tests for General Transaction Lookup RBAC & Default Seeding.
"""
import os
import sys
from types import SimpleNamespace
from unittest.mock import patch

import pytest
from fastapi import HTTPException
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import database
import models
from routers.config_router import (
    DEFAULT_GENERAL_EXPENSE_CATEGORIES,
    DEFAULT_GENERAL_INCOME_CATEGORIES,
    _check_lookup_permission,
    _ensure_category_defaults_seeded,
)


def test_ledger_user_allowed_for_general_txn_lookups():
    fake_db = object()
    user = SimpleNamespace(id=42, role="Accountant", is_global_admin=False)

    with patch("routers.config_router.RBACService.is_read_only_user", return_value=False), \
         patch(
             "routers.config_router.RBACService.get_user_effective_permissions",
             return_value={"ledger.daily.manage"},
         ):
        for cat in (
            "General Expense Category",
            "General Income Category",
            "Transaction Category",
            "Payment Mode",
        ):
            assert _check_lookup_permission(fake_db, user, 1, cat, "create") is True
            assert _check_lookup_permission(fake_db, user, 1, cat, "view") is True


def test_unauthorized_and_readonly_blocked_from_creating_general_txn_lookups():
    fake_db = object()
    user = SimpleNamespace(id=99, role="User", is_global_admin=False)

    with patch("routers.config_router.RBACService.is_read_only_user", return_value=True):
        with pytest.raises(HTTPException) as exc:
            _check_lookup_permission(fake_db, user, 1, "General Expense Category", "create")
        assert exc.value.status_code == 403

    with patch("routers.config_router.RBACService.is_read_only_user", return_value=False), \
         patch("routers.config_router.RBACService.get_user_effective_permissions", return_value={"sales.invoices.view"}):
        with pytest.raises(HTTPException) as exc:
            _check_lookup_permission(fake_db, user, 1, "General Income Category", "create")
        assert exc.value.status_code == 403


def test_general_expense_and_income_seeding_idempotent_in_memory():
    engine = create_engine("sqlite:///:memory:")
    models.Base.metadata.create_all(bind=engine, tables=[models.AppConfiguration.__table__])
    Session = sessionmaker(bind=engine)
    db = Session()
    try:
        _ensure_category_defaults_seeded(
            db, "General Expense Category", DEFAULT_GENERAL_EXPENSE_CATEGORIES, company_id=10
        )
        _ensure_category_defaults_seeded(
            db, "General Income Category", DEFAULT_GENERAL_INCOME_CATEGORIES, company_id=10
        )

        exp_rows = db.query(models.AppConfiguration).filter_by(
            category="General Expense Category", company_id=10
        ).all()
        inc_rows = db.query(models.AppConfiguration).filter_by(
            category="General Income Category", company_id=10
        ).all()

        assert len(exp_rows) == len(DEFAULT_GENERAL_EXPENSE_CATEGORIES)
        assert len(inc_rows) == len(DEFAULT_GENERAL_INCOME_CATEGORIES)

        # Delete one seeded item and re-run seeding: deletion must be preserved!
        db.delete(exp_rows[0])
        db.commit()
        _ensure_category_defaults_seeded(
            db, "General Expense Category", DEFAULT_GENERAL_EXPENSE_CATEGORIES, company_id=10
        )
        exp_after = db.query(models.AppConfiguration).filter_by(
            category="General Expense Category", company_id=10
        ).all()
        assert len(exp_after) == len(DEFAULT_GENERAL_EXPENSE_CATEGORIES) - 1
    finally:
        db.close()
