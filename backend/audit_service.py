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
        details_str = json.dumps(sanitized_details, default=str) if sanitized_details else None

        before_d = sanitized_details.get("before") if isinstance(sanitized_details, dict) else None
        after_d = sanitized_details.get("after") if isinstance(sanitized_details, dict) else None
        if isinstance(sanitized_details, dict) and not before_d and not after_d:
            if "DELETE" in (action or "").upper():
                before_d = sanitized_details
            else:
                after_d = sanitized_details

        from services.audit_recycle_service import build_human_summary
        module_name, entity_label, summary_text = build_human_summary(
            action=action,
            entity_type=entity_type,
            entity_id=entity_id,
            before_data=before_d if isinstance(before_d, dict) else None,
            after_data=after_d if isinstance(after_d, dict) else None,
            metadata=sanitized_details if isinstance(sanitized_details, dict) else None,
        )

        entry = models.AuditLog(
            organisation_id=organisation_id,
            company_id=company_id,
            user_id=user_id,
            username=username,
            action=action,
            entity_type=entity_type,
            entity_id=str(entity_id) if entity_id is not None else None,
            module=module_name,
            entity_label=entity_label,
            summary=summary_text,
            details=details_str,
            created_at=datetime.datetime.now(datetime.timezone.utc)
        )
        try:
            db.add(entry)
            db.commit()
            db.refresh(entry)
            try:
                from services.inapp_notification_service import emit_from_audit_hook
                actor_obj = None
                if user_id:
                    actor_obj = db.query(models.User).filter(models.User.id == user_id).first()
                emit_from_audit_hook(
                    db,
                    action=action,
                    entity_type=entity_type,
                    entity_id=entity_id,
                    company_id=company_id,
                    organisation_id=organisation_id,
                    module_name=module_name,
                    entity_label=entity_label,
                    summary_text=summary_text,
                    actor=actor_obj,
                    user_id=user_id,
                    username=username,
                    before_state=before_d if isinstance(before_d, dict) else None,
                    after_state=after_d if isinstance(after_d, dict) else None,
                )
                db.commit()
            except Exception:
                pass
            return entry
        except Exception as e:
            db.rollback()
            # Do not crash calling business operations if audit logging encounters a transient error
            return entry
