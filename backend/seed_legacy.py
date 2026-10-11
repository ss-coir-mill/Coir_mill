import sys
import os
sys.path.append(os.path.dirname(__file__))
from database import SessionLocal
import models
import auth

def seed_legacy_company():
    db = SessionLocal()
    try:
        # Check if legacy company exists
        legacy_company = db.query(models.Company).filter(models.Company.id == 1).first()
        if not legacy_company:
            print("Creating Legacy Company (ID 1)...")
            legacy_company = models.Company(id=1, name="Legacy System Default")
            db.add(legacy_company)
            db.commit()
            db.refresh(legacy_company)
        else:
            print("Legacy Company already exists.")

        # Ensure all users belong to the legacy company
        users = db.query(models.User).all()
        for user in users:
            membership = db.query(models.CompanyUser).filter(
                models.CompanyUser.user_id == user.id,
                models.CompanyUser.company_id == legacy_company.id
            ).first()
            if not membership:
                print(f"Assigning user {user.username} to Legacy Company...")
                new_membership = models.CompanyUser(user_id=user.id, company_id=legacy_company.id, role=user.role or "Admin")
                db.add(new_membership)
        
        # Assign ALL orphaned business records to the Legacy Company
        for mapper in models.Base.registry.mappers:
            model_class = mapper.class_
            if hasattr(model_class, 'company_id') and model_class != models.CompanyUser and model_class != models.Company:
                orphans = db.query(model_class).filter(model_class.company_id == None).all()
                if orphans:
                    print(f"Assigning {len(orphans)} orphaned {model_class.__name__} records to Legacy Company...")
                    for record in orphans:
                        record.company_id = legacy_company.id
            
        db.commit()
        print("Legacy company initialization complete.")
    except Exception as e:
        print(f"Error seeding legacy company: {e}")
        db.rollback()
    finally:
        db.close()

if __name__ == "__main__":
    seed_legacy_company()

