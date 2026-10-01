import traceback
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
import models

try:
    engine = create_engine("sqlite:///./database.db", connect_args={"check_same_thread": False})
    SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
    db = SessionLocal()

    # update DB
    filename = "test.jpg"
    comp = db.query(models.CompanyProfile).first()
    if comp:
        comp.logo_filename = filename
    else:
        comp = models.CompanyProfile(company_name="SSCoirMills", address="", phone="", gst="", email="", owner="", logo_filename=filename)
        db.add(comp)
    db.commit()
    print("Success updating DB.")
except Exception as e:
    traceback.print_exc()
