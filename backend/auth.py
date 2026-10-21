from datetime import datetime, timedelta
from typing import Optional
from jose import JWTError, jwt
from passlib.context import CryptContext
from sqlalchemy.orm import Session
from fastapi import Depends, HTTPException, status, Header
from fastapi.security import OAuth2PasswordBearer
import models, database

# to get a string like this run:
# openssl rand -hex 32
SECRET_KEY = "dummy_secret_key_for_local_development"
ALGORITHM = "HS256"
ACCESS_TOKEN_EXPIRE_MINUTES = 60 * 24 * 7 # 7 days

import secrets
pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")
oauth2_scheme = OAuth2PasswordBearer(tokenUrl="auth/token")

def is_bcrypt_or_modern_hash(value: str) -> bool:
    """Returns True if the string matches recognized secure password hash formats."""
    if not value or not isinstance(value, str):
        return False
    return value.startswith(("$2b$", "$2a$", "$2y$", "$argon2id$", "$argon2i$", "$pbkdf2-sha256$"))

def verify_and_update_password(plain_password: str, hashed_password: str):
    """
    Verifies a password against the stored credential.
    Supports modern bcrypt, re-hashes deprecated hashes, and safely migrates
    legacy plaintext strings using constant-time comparison without logging secrets.
    Returns (is_valid: bool, updated_hash: Optional[str]).
    """
    if not hashed_password:
        return False, None

    if is_bcrypt_or_modern_hash(hashed_password):
        try:
            is_valid = pwd_context.verify(plain_password, hashed_password)
            if is_valid:
                if pwd_context.needs_update(hashed_password):
                    return True, pwd_context.hash(plain_password)
                return True, None
            return False, None
        except Exception:
            return False, None
    else:
        # Detected legacy plaintext credential: verify using constant-time comparison
        if secrets.compare_digest(plain_password, hashed_password):
            # Controlled transparent upgrade to modern bcrypt hash
            new_hash = pwd_context.hash(plain_password)
            return True, new_hash
        return False, None

def verify_password(plain_password, hashed_password):
    is_valid, _ = verify_and_update_password(plain_password, hashed_password)
    return is_valid

def get_password_hash(password):
    return pwd_context.hash(password)

def get_user(db: Session, username: str):
    return db.query(models.User).filter(models.User.username == username).first()

def create_access_token(data: dict, expires_delta: Optional[timedelta] = None):
    to_encode = data.copy()
    if expires_delta:
        expire = datetime.utcnow() + expires_delta
    else:
        expire = datetime.utcnow() + timedelta(minutes=15)
    to_encode.update({"exp": expire})
    encoded_jwt = jwt.encode(to_encode, SECRET_KEY, algorithm=ALGORITHM)
    return encoded_jwt

def setup_default_admin(db: Session):
    admin_user = get_user(db, "admin")
    if not admin_user:
        hashed_password = get_password_hash("admin")
        db_user = models.User(
            username="admin",
            hashed_password=hashed_password,
            role="Admin",
            designation="System Admin"
        )
        db.add(db_user)
        db.commit()

def get_current_user(token: str = Depends(oauth2_scheme), db: Session = Depends(database.get_db)):
    credentials_exception = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Could not validate credentials",
        headers={"WWW-Authenticate": "Bearer"},
    )
    try:
        payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
        username: str = payload.get("sub")
        if username is None:
            raise credentials_exception
    except JWTError:
        raise credentials_exception
    user = get_user(db, username=username)
    if user is None:
        raise credentials_exception
    return user

def get_current_company_id(x_company_id: int = Header(...), current_user: models.User = Depends(get_current_user), db: Session = Depends(database.get_db)):
    company = db.query(models.Company).filter(models.Company.id == x_company_id).first()
    if not company:
        raise HTTPException(status_code=404, detail=f"Company with ID {x_company_id} does not exist.")

    if company.status and company.status != "Active":
        raise HTTPException(status_code=403, detail=f"Company '{company.name}' is not active (current status: {company.status}).")

    # 1. Global / SuperAdmin bypass
    if current_user.is_global_admin or current_user.role == "SuperAdmin":
        return x_company_id

    # 2. Direct Company Membership check
    membership = db.query(models.CompanyUser).filter(
        models.CompanyUser.user_id == current_user.id,
        models.CompanyUser.company_id == x_company_id
    ).first()

    # 3. Check Organisation Admin Status if no direct company membership
    if not membership and company.organisation_id:
        org_admin = db.query(models.OrganisationUser).filter(
            models.OrganisationUser.organisation_id == company.organisation_id,
            models.OrganisationUser.user_id == current_user.id,
            models.OrganisationUser.role == "OrgAdmin"
        ).first()
        if org_admin:
            return x_company_id

    if not membership:
        raise HTTPException(status_code=403, detail=f"User '{current_user.username}' is not authorized for company '{company.name}'.")

    return x_company_id


