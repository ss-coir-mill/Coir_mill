
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from auth import get_password_hash
import models
from database import SQLALCHEMY_DATABASE_URL

engine = create_engine(SQLALCHEMY_DATABASE_URL, connect_args={"check_same_thread": False})
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

def reset_admin_password():
    db = SessionLocal()
    try:
        admin_user = db.query(models.User).filter(models.User.username == "admin").first()
        if admin_user:
            admin_user.hashed_password = get_password_hash("admin")
            db.commit()
            print("Admin password reset to 'admin'.")
        else:
            print("Admin user not found.")
    finally:
        db.close()

if __name__ == "__main__":
    reset_admin_password()
