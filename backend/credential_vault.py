"""
Credential Vault for Sensitive Notification Provider Secrets
Provides secure encryption at rest, decryption for dispatch, and UI masking.
Prevents plain credentials from ever appearing in API responses, logs, or audits.
"""

import base64
import hashlib
from typing import Optional
from cryptography.fernet import Fernet
import auth

def _get_fernet() -> Fernet:
    secret = (getattr(auth, "SECRET_KEY", "") or "").strip()
    if not secret:
        raise RuntimeError("auth.SECRET_KEY must be configured.")
    key = base64.urlsafe_b64encode(hashlib.sha256(secret.encode()).digest())
    return Fernet(key)

def encrypt_credential(plain: Optional[str]) -> Optional[str]:
    """Encrypts a plaintext secret into an encrypted ciphertext string."""
    if not plain or not str(plain).strip():
        return None
    f = _get_fernet()
    return f.encrypt(str(plain).strip().encode()).decode()

def decrypt_credential(cipher: Optional[str]) -> Optional[str]:
    """Decrypts ciphertext back into the original secret."""
    if not cipher or not str(cipher).strip():
        return None
    try:
        f = _get_fernet()
        return f.decrypt(str(cipher).strip().encode()).decode()
    except Exception:
        return None

def mask_credential(value: Optional[str]) -> str:
    """Returns a safe masked representation for UI presentation."""
    if not value or not str(value).strip():
        return ""
    return "••••••••••••"

