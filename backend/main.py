import os
import sys

# Ensure backend directory is in sys.path for cloud runners (Render, Docker, etc.)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fastapi import FastAPI
from fastapi.staticfiles import StaticFiles
from fastapi.middleware.cors import CORSMiddleware
from database import engine, Base, SessionLocal
import models
import auth
import schema_reconciler

from routers import (
    auth_router, config_router, hr_router, inventory_router, sales_router,
    vendor_router, product_type_router, ledger_router, sync_router,
    document_router, organisation_router, role_router, audit_router
)

# 1. Automated Schema Reconciliation: ensures all model tables & columns exist in DB
try:
    schema_reconciler.reconcile_schema(engine)
except Exception as e:
    print(f"[main] Note during schema reconciliation: {e}")

# 2. Sequential migrations
import migrate_wage_payroll
try:
    migrate_wage_payroll.migrate()
except Exception:
    pass

import migrate_purchase_payment
try:
    migrate_purchase_payment.migrate()
except Exception:
    pass

import migrate_registry
try:
    migrate_registry.migrate_registry(engine)
except Exception:
    pass

import migrate_consolidation
try:
    migrate_consolidation.migrate_consolidation()
except Exception:
    pass

import migrate_org_company_credentials
try:
    migrate_org_company_credentials.migrate()
except Exception:
    pass

import migrate_master_restructure
try:
    migrate_master_restructure.run_master_restructure_migration()
except Exception:
    pass

# 3. Create Default Admin safely
db = SessionLocal()
try:
    auth.setup_default_admin(db)
except Exception as e:
    print(f"[main] Note setting up default admin: {e}")
finally:
    db.close()

app = FastAPI(title="Account Manager API")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(auth_router.router)
app.include_router(config_router.router)
app.include_router(hr_router.router)
app.include_router(inventory_router.router)
app.include_router(sales_router.router)
app.include_router(vendor_router.router)
app.include_router(product_type_router.router)
app.include_router(ledger_router.router)
app.include_router(sync_router.router)
app.include_router(document_router.router)
app.include_router(organisation_router.router)
app.include_router(role_router.router)
app.include_router(audit_router.router)


import os
if not os.path.exists("uploads"):
    os.makedirs("uploads")
app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")

@app.get("/")
def read_root():
    return {"message": "Welcome to the Account Manager API"}

@app.get("/health")
def health_check():
    return {"status": "healthy", "service": "Account Manager API"}



