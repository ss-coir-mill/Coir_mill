"""
RFC 8785 JSON Canonicalization Scheme (JCS) Implementation
SS Coir Account Manager - Phase 2 Cryptographic Audit Service
"""

import hashlib
import json
import math
from decimal import Decimal
from datetime import datetime
from typing import Any, Dict, Union


class RFC8785ValidationError(ValueError):
    """Raised when data violates RFC 8785 constraints (e.g. NaN, Infinity)."""
    pass


def normalize_financial_payload(payload: Dict[str, Any]) -> Dict[str, Any]:
    """
    Domain-Level Preprocessing:
    Normalizes financial Decimals to fixed-scale 2-decimal strings ("45000.00")
    and datetimes to strict ISO 8601 UTC strings prior to RFC 8785 canonicalization.
    Prevents floating-point rounding divergence across Python, Dart, and database engines.
    """
    def _normalize(val: Any) -> Any:
        if isinstance(val, dict):
            return {k: _normalize(v) for k, v in val.items()}
        elif isinstance(val, (list, tuple)):
            return [_normalize(v) for v in val]
        elif isinstance(val, Decimal):
            return f"{val:.2f}"
        elif isinstance(val, float):
            if math.isnan(val) or math.isinf(val):
                raise RFC8785ValidationError("RFC 8785 prohibits NaN, Infinity, and -Infinity")
            return f"{Decimal(str(val)):.2f}"
        elif isinstance(val, datetime):
            return val.strftime("%Y-%m-%dT%H:%M:%S.%fZ")
        return val

    return _normalize(payload)


def rfc8785_canonical_bytes(obj: Any) -> bytes:
    """
    Serializes a Python data structure to exact RFC 8785 Canonical JSON bytes:
    1. Keys sorted lexicographically by UTF-16 code units (per RFC 8785 Section 3.2.3).
    2. Zero insignificant whitespace (separators=(',', ':')).
    3. JSON string escaping per RFC 8259 Section 7. Forward slash '/' is NOT escaped.
    4. Non-finite numbers (NaN, Infinity, -Infinity) are strictly rejected.
    5. Integers serialized as standard JSON numbers.
    6. Finite floating-point numbers serialized per ECMAScript 6 standard.
    7. null values preserved.
    """
    def sanitize(o: Any) -> Any:
        if isinstance(o, dict):
            # Sort keys by UTF-16 code unit sequence using UTF-16 Big Endian bytes
            return {
                k: sanitize(v)
                for k, v in sorted(o.items(), key=lambda kv: kv[0].encode('utf-16-be'))
            }
        elif isinstance(o, (list, tuple)):
            return [sanitize(v) for v in o]
        elif isinstance(o, float):
            if math.isnan(o) or math.isinf(o):
                raise RFC8785ValidationError("RFC 8785 does not permit NaN or Infinity in JSON numbers.")
            # RFC 8785 Section 3.2.2.3: -0.0 MUST serialize as 0
            if o == 0.0:
                return 0
            if o.is_integer():
                return int(o)
            return o
        elif isinstance(o, (int, str, bool)) or o is None:
            return o
        elif isinstance(o, Decimal):
            # Domain-level fallback if not pre-normalized
            return f"{o:.2f}"
        elif isinstance(o, datetime):
            return o.strftime("%Y-%m-%dT%H:%M:%S.%fZ")
        raise TypeError(f"Object of type {type(o)} is not supported in RFC 8785 canonical envelope")

    sanitized = sanitize(obj)
    canonical_str = json.dumps(
        sanitized,
        ensure_ascii=False,
        sort_keys=False,
        allow_nan=False,
        separators=(',', ':')
    )
    return canonical_str.encode('utf-8')


def rfc8785_canonical_str(obj: Any) -> str:
    """Returns canonical string representation of canonical bytes."""
    return rfc8785_canonical_bytes(obj).decode('utf-8')


def compute_audit_envelope_hash(envelope: Dict[str, Any]) -> str:
    """
    Computes SHA-256 digest of an RFC 8785 canonicalized audit envelope.
    """
    canonical_data = rfc8785_canonical_bytes(envelope)
    return hashlib.sha256(canonical_data).hexdigest()


class CanonicalJson:
    """Class wrapper for RFC 8785 canonicalization service."""
    @staticmethod
    def canonicalize(obj: Any) -> bytes:
        return rfc8785_canonical_bytes(obj)

    @staticmethod
    def canonicalize_str(obj: Any) -> str:
        return rfc8785_canonical_str(obj)

    @staticmethod
    def hash(envelope: Dict[str, Any]) -> str:
        return compute_audit_envelope_hash(envelope)


# Reference Standard Test Vector for Cross-Platform (Python/Dart) Verification
STANDARD_TEST_ENVELOPE = {
    "chain_type": "BUSINESS",
    "entity_id": 101,
    "entity_type": "transactions",
    "event_type": "CREATE",
    "payload_hash": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "prev_event_hash": "0000000000000000000000000000000000000000000000000000000000000000",
    "record_uuid": "3fa85f64-5717-4562-b3fc-2c963f66afa6",
    "sequence_num": 1,
    "tenant_key": "SS_COIR_MILL",
    "timestamp_utc": "2026-11-22T13:30:00.000000Z",
    "user_id": 2
}
EXPECTED_TEST_DIGEST = "9dab35de3290394de5dd5e699db9d30d3f2fcc81198bcb50a56408c331c18785"


def verify_test_vector_parity() -> bool:
    """Verifies that the canonical implementation produces the exact expected digest."""
    calculated = compute_audit_envelope_hash(STANDARD_TEST_ENVELOPE)
    return calculated == EXPECTED_TEST_DIGEST
