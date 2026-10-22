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
    # Only Admin, SuperAdmin, Owner, OrgAdmin, or CompanyAdmin can create users
    is_admin = current_user.role in ("Admin", "SuperAdmin", "Owner", "OrgAdmin", "CompanyAdmin") or getattr(current_user, "is_global_admin", False)
    if not is_admin:
        raise HTTPException(status_code=403, detail="Not authorized to create users")

    db_user = auth.get_user(db, username=user.username)
    if db_user:
        raise HTTPException(status_code=400, detail="Username already registered")
    
    hashed_password = auth.get_password_hash(user.password)
    comp_id = getattr(user, "company_id", None) or 1
    new_user = models.User(
        username=user.username,
        name=user.name or user.username,
        relevant_account_id=user.relevant_account_id,
        hashed_password=hashed_password,
        designation=user.designation,
        phone=user.phone,
        role=user.role,
        status=getattr(user, "status", None) or "Active",
        company_id=comp_id
    )
    db.add(new_user)
    db.commit()
    db.refresh(new_user)

    # Sync role to models.UserCompanyPermission if matching role is found
    if new_user.role and new_user.company_id:
        role_obj = db.query(models.Role).filter(
            (models.Role.name == new_user.role) | (models.Role.code == new_user.role)
        ).first()
        if role_obj:
            ucp = models.UserCompanyPermission(
                user_id=new_user.id,
                company_id=new_user.company_id,
                role_id=role_obj.id,
                is_granted=True
            )
            db.add(ucp)
            db.commit()

    return new_user

@router.get("/users", response_model=list[schemas.User])
def read_users(
    skip: int = 0,
    limit: int = 100,
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    users = db.query(models.User).order_by(models.User.id.asc()).offset(skip).limit(limit).all()
    return users

@router.put("/users/{user_id}", response_model=schemas.User)
def update_user(
    user_id: int,
    user_data: dict = Body(...),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    # Only self or Admin/Owner/OrgAdmin/CompanyAdmin can update a user
    is_admin = current_user.role in ("Admin", "SuperAdmin", "Owner", "OrgAdmin", "CompanyAdmin") or getattr(current_user, "is_global_admin", False)
    if current_user.id != user_id and not is_admin:
        raise HTTPException(status_code=403, detail="Not authorized to update this user")

    db_user = db.query(models.User).filter(models.User.id == user_id).first()
    if not db_user:
        raise HTTPException(status_code=404, detail="User not found")
    
    if "username" in user_data and user_data["username"]:
        new_uname = str(user_data["username"]).strip()
        if not is_admin and new_uname != db_user.username:
            raise HTTPException(status_code=403, detail="Only administrators can change usernames")
        if new_uname != db_user.username:
            existing = db.query(models.User).filter(models.User.username == new_uname, models.User.id != user_id).first()
            if existing:
                raise HTTPException(status_code=400, detail=f"Username '{new_uname}' is already in use by another user")
            db_user.username = new_uname

    if "name" in user_data:
        db_user.name = user_data["name"]

    if "relevant_account_id" in user_data:
        db_user.relevant_account_id = user_data["relevant_account_id"]

    if "company_id" in user_data and user_data["company_id"] is not None:
        db_user.company_id = user_data["company_id"]

    if "status" in user_data and user_data["status"]:
        db_user.status = str(user_data["status"]).strip()
        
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
        role_name = str(user_data["role"]).strip()
        db_user.role = role_name
        
        # Also sync to models.UserCompanyPermission if role exists
        role_obj = db.query(models.Role).filter(
            (models.Role.name == role_name) | (models.Role.code == role_name)
        ).first()
        if role_obj and db_user.company_id:
            ucp = db.query(models.UserCompanyPermission).filter(
                models.UserCompanyPermission.user_id == db_user.id,
                models.UserCompanyPermission.company_id == db_user.company_id,
            ).first()
            if ucp:
                ucp.role_id = role_obj.id
            else:
                ucp = models.UserCompanyPermission(
                    user_id=db_user.id,
                    company_id=db_user.company_id,
                    role_id=role_obj.id,
                    is_granted=True
                )
                db.add(ucp)
        
    db.commit()
    db.refresh(db_user)
    return db_user

@router.patch("/users/{user_id}/status")
def update_user_status(
    user_id: int,
    status_data: dict = Body(...),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    is_admin = current_user.role in ("Admin", "SuperAdmin", "Owner", "OrgAdmin", "CompanyAdmin") or getattr(current_user, "is_global_admin", False)
    if not is_admin:
        raise HTTPException(status_code=403, detail="Only administrators can update user status")
    db_user = db.query(models.User).filter(models.User.id == user_id).first()
    if not db_user:
        raise HTTPException(status_code=404, detail="User not found")
    new_status = status_data.get("status")
    if not new_status:
        raise HTTPException(status_code=400, detail="status is required")
    db_user.status = str(new_status).strip()
    db.commit()
    db.refresh(db_user)
    return {"status": "success", "user_id": user_id, "new_status": db_user.status}

@router.delete("/users/{user_id}")
def delete_user(
    user_id: int,
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(database.get_db)
):
    is_admin = current_user.role in ("Admin", "SuperAdmin", "Owner", "OrgAdmin", "CompanyAdmin") or getattr(current_user, "is_global_admin", False)
    if not is_admin:
        raise HTTPException(status_code=403, detail="Only administrators can delete users")
    
    if current_user.id == user_id:
        raise HTTPException(status_code=400, detail="Cannot delete your own administrative user")

    db_user = db.query(models.User).filter(models.User.id == user_id).first()
    if not db_user:
        raise HTTPException(status_code=404, detail="User not found")
        
    # Clean up company permissions
    db.query(models.UserCompanyPermission).filter(models.UserCompanyPermission.user_id == user_id).delete(synchronize_session=False)
    db.delete(db_user)
    db.commit()
    return {"status": "success"}


