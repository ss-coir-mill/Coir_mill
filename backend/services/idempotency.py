"""
Two-Phase Idempotency Protocol Service
SS Coir Account Manager - Phase 2 Concurrency & Duplicate Prevention
"""

import hashlib
import json
from datetime import datetime, timedelta
from typing import Optional, Tuple, Any, Dict
from fastapi import HTTPException
from sqlalchemy.orm import Session


class IdempotencyConflictException(HTTPException):
    """Raised when an idempotency key is reused with mismatched parameters or in-progress."""
    def __init__(self, status_code: int, detail: str):
        super().__init__(status_code=status_code, detail=detail)


class IdempotencyService:
    """
    Manages client-supplied X-Idempotency-Key headers:
    1. Computes SHA-256(key + user_id) as key_hash.
    2. Validates request_hash = SHA-256(request_payload).
    3. Manages two-phase lifecycle: PROCESSING -> COMPLETED or FAILED.
    """

    @staticmethod
    def generate_key_hash(idempotency_key: str, user_id: int) -> str:
        preimage = f"{user_id}:{idempotency_key}".encode('utf-8')
        return hashlib.sha256(preimage).hexdigest()

    @staticmethod
    def generate_request_hash(payload: Any) -> str:
        serialized = json.dumps(payload, sort_keys=True, default=str).encode('utf-8')
        return hashlib.sha256(serialized).hexdigest()

    @staticmethod
    def evaluate_key_state(
        cached_row: Optional[Any],
        request_hash: str
    ) -> Tuple[Optional[int], Optional[Dict[str, Any]]]:
        """
        Evaluates cached idempotency key state.
        Returns (response_code, response_body) if already COMPLETED.
        Raises HTTP 422 if request_hash differs.
        Raises HTTP 409 if status is PROCESSING and unexpired.
        Returns (None, None) if key can be reserved.
        """
        if not cached_row:
            return None, None

        stored_req_hash = getattr(cached_row, 'request_hash', None)
        status = getattr(cached_row, 'status', None)
        expires_at = getattr(cached_row, 'expires_at', datetime.min)

        # Rejection Rule: Same key with different request payload
        if stored_req_hash and stored_req_hash != request_hash:
            raise IdempotencyConflictException(
                status_code=422,
                detail="Idempotency key reused with mismatched request payload."
            )

        # In-Progress Rule: Same key currently processing
        if status == 'PROCESSING':
            if expires_at > datetime.utcnow():
                raise IdempotencyConflictException(
                    status_code=409,
                    detail="Identical request with this idempotency key is currently processing. Retry shortly."
                )
            # Expired processing reservation can be reclaimed
            return None, None

        # Completed Rule: Return cached result
        if status == 'COMPLETED':
            return getattr(cached_row, 'response_code', 200), getattr(cached_row, 'response_body', {})

        return None, None
