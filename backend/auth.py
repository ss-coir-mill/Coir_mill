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

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")
oauth2_scheme = OAuth2PasswordBearer(tokenUrl="auth/token")

def verify_password(plain_password, hashed_password):
    return pwd_context.verify(plain_password, hashed_password)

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
    # Verify the user belongs to the company
    membership = db.query(models.CompanyUser).filter(
        models.CompanyUser.user_id == current_user.id,
        models.CompanyUser.company_id == x_company_id
    ).first()
    if not membership and current_user.role != 'SuperAdmin': # Optional override
        raise HTTPException(status_code=403, detail="Not authorized for this company")
    return x_company_id

