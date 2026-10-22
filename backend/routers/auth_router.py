from fastapi import APIRouter, Depends, HTTPException, status, Body
from fastapi.security import OAuth2PasswordRequestForm
from sqlalchemy.orm import Session
from datetime import timedelta
import models, schemas, auth, database

router = APIRouter(prefix="/auth", tags=["auth"])

@router.post("/token", response_model=schemas.Token)
def login_for_access_token(form_data: OAuth2PasswordRequestForm = Depends(), db: Session = Depends(database.get_db)):
    user = auth.get_user(db, username=form_data.username)
    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Incorrect username or password",
            headers={"WWW-Authenticate": "Bearer"},
        )
    
    is_valid, updated_hash = auth.verify_and_update_password(form_data.password, user.hashed_password)
    if not is_valid:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Incorrect username or password",
            headers={"WWW-Authenticate": "Bearer"},
        )
    
    # Transparently upgrade legacy hash/plaintext to modern bcrypt on successful login
    if updated_hash:
        user.hashed_password = updated_hash
        db.commit()

    access_token_expires = timedelta(minutes=auth.ACCESS_TOKEN_EXPIRE_MINUTES)
    access_token = auth.create_access_token(
        data={"sub": user.username}, expires_delta=access_token_expires
    )
    return {"access_token": access_token, "token_type": "bearer"}

@router.post("/change-password")
def change_password(
    data: dict = Body(...),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    old_password = data.get("old_password")
    new_password = data.get("new_password")
    if not old_password or not new_password:
        raise HTTPException(status_code=400, detail="old_password and new_password are required")
    
    is_valid, _ = auth.verify_and_update_password(old_password, current_user.hashed_password)
    if not is_valid:
        raise HTTPException(status_code=400, detail="Incorrect current password")
    
    current_user.hashed_password = auth.get_password_hash(new_password)
    db.commit()
    return {"status": "success", "message": "Password changed successfully"}

@router.post("/users", response_model=schemas.User)
def create_user(
    user: schemas.UserCreate,
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    # Only Admin, SuperAdmin, or OrgAdmin can create users
    if current_user.role not in ("Admin", "SuperAdmin") and not current_user.is_global_admin:
        raise HTTPException(status_code=403, detail="Not authorized to create users")

    db_user = auth.get_user(db, username=user.username)
    if db_user:
        raise HTTPException(status_code=400, detail="Username already registered")
    
    hashed_password = auth.get_password_hash(user.password)
    new_user = models.User(
        username=user.username,
        name=user.name or user.username,
        relevant_account_id=user.relevant_account_id,
        hashed_password=hashed_password,
        designation=user.designation,
        phone=user.phone,
        role=user.role,
        company_id=getattr(user, "company_id", None) or 1
    )
    db.add(new_user)
    db.commit()
    db.refresh(new_user)
    return new_user

@router.get("/users", response_model=list[schemas.User])
def read_users(
    skip: int = 0,
    limit: int = 100,
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    users = db.query(models.User).offset(skip).limit(limit).all()
    return users

@router.put("/users/{user_id}", response_model=schemas.User)
def update_user(
    user_id: int,
    user_data: dict = Body(...),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    # Only self or Admin can update a user
    is_admin = current_user.role in ("Admin", "SuperAdmin") or current_user.is_global_admin
    if current_user.id != user_id and not is_admin:
        raise HTTPException(status_code=403, detail="Not authorized to update this user")

    db_user = db.query(models.User).filter(models.User.id == user_id).first()
    if not db_user:
        raise HTTPException(status_code=404, detail="User not found")
    
    if "username" in user_data and user_data["username"]:
        if not is_admin and user_data["username"] != db_user.username:
            raise HTTPException(status_code=403, detail="Only administrators can change usernames")
        db_user.username = user_data["username"]

    if "name" in user_data:
        db_user.name = user_data["name"]

    if "relevant_account_id" in user_data:
        db_user.relevant_account_id = user_data["relevant_account_id"]

    if "company_id" in user_data:
        db_user.company_id = user_data["company_id"]
        
    if "password" in user_data and user_data["password"]:
        db_user.hashed_password = auth.get_password_hash(user_data["password"])
    elif "hashed_password" in user_data and user_data["hashed_password"]:
        val = user_data["hashed_password"]
        if auth.is_bcrypt_or_modern_hash(val):
            db_user.hashed_password = val
        else:
            db_user.hashed_password = auth.get_password_hash(val)

    if "designation" in user_data:
        db_user.designation = user_data["designation"]
    if "phone" in user_data:
        db_user.phone = user_data["phone"]
    if "role" in user_data and user_data["role"]:
        if not is_admin:
            raise HTTPException(status_code=403, detail="Only administrators can change roles")
        db_user.role = user_data["role"]
        
    db.commit()
    db.refresh(db_user)
    return db_user

@router.delete("/users/{user_id}")
def delete_user(
    user_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    is_admin = current_user.role in ("Admin", "SuperAdmin") or current_user.is_global_admin
    if not is_admin:
        raise HTTPException(status_code=403, detail="Only administrators can delete users")
    
    if current_user.id == user_id:
        raise HTTPException(status_code=400, detail="Cannot delete your own administrative user")

    db_user = db.query(models.User).filter(models.User.id == user_id).first()
    if not db_user:
        raise HTTPException(status_code=404, detail="User not found")
    db.delete(db_user)
    db.commit()
    return {"status": "success"}

