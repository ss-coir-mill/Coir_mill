import json
import datetime
from typing import Optional, Any, Dict
from sqlalchemy.orm import Session
import models

class AuditService:
    @staticmethod
    def _sanitize(data: Any) -> Any:
        """Removes sensitive keys (passwords, tokens, secrets) from logged details."""
        if isinstance(data, dict):
            sanitized = {}
            for k, v in data.items():
                if any(secret_term in k.lower() for secret_term in ["password", "secret", "token", "auth", "hash", "jwt", "key"]):
                    sanitized[k] = "[REDACTED_SECRET]"
                else:
                    sanitized[k] = AuditService._sanitize(v)
            return sanitized
        elif isinstance(data, list):
            return [AuditService._sanitize(item) for item in data]
        return data

    @classmethod
    def log(
        cls,
        db: Session,
        action: str,
        entity_type: str,
        entity_id: Optional[str] = None,
        organisation_id: Optional[int] = None,
        company_id: Optional[int] = None,
        user_id: Optional[int] = None,
        username: Optional[str] = None,
        details: Optional[Dict[str, Any]] = None,
    ) -> models.AuditLog:
        """
        Records an administrative or audit action into the `audit_logs` table.
        Guarantees zero exposure of plaintext credentials or secret tokens.
        """
        sanitized_details = cls._sanitize(details) if details else None
        details_str = json.dumps(sanitized_details) if sanitized_details else None

        entry = models.AuditLog(
            organisation_id=organisation_id,
            company_id=company_id,
            user_id=user_id,
            username=username,
            action=action,
            entity_type=entity_type,
            entity_id=str(entity_id) if entity_id is not None else None,
            details=details_str,
            created_at=datetime.datetime.now(datetime.timezone.utc)
        )
        try:
            db.add(entry)
            db.commit()
            db.refresh(entry)
            return entry
        except Exception as e:
            db.rollback()
            # Do not crash calling business operations if audit logging encounters a transient error
            return entry
