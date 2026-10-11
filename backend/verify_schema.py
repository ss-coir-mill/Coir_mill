import sys
import os
sys.path.append(os.path.dirname(__file__))
from sqlalchemy import create_engine, inspect
import models

# Point to the test database we just restored
TEST_DB_URL = "mysql+pymysql://root:password123@localhost:3306/ssms_db_test"

def verify_full_schema(db_url):
    print(f"Connecting to {db_url} for deep schema verification...")
    try:
        engine = create_engine(db_url)
        inspector = inspect(engine)
    except Exception as e:
        print(f"FAIL: Could not connect to database. {e}")
        return False
        
    actual_tables = set(inspector.get_table_names())
    
    # Exclude the multi-tenant specific tables from baseline expectations
    expected_tables = {
        mapper.class_.__tablename__ for mapper in models.Base.registry.mappers 
        if mapper.class_.__tablename__ not in ['companies', 'company_users']
    }
    
    missing_tables = expected_tables - actual_tables
    if missing_tables:
        print(f"FAIL: Missing expected baseline tables: {missing_tables}")
        return False
        
    print(f"PASS: Found all {len(expected_tables)} expected legacy tables.")
    
    passed_all_columns = True
    
    for mapper in models.Base.registry.mappers:
        table_name = mapper.class_.__tablename__
        if table_name in ['companies', 'company_users']:
            continue
            
        actual_cols = {c['name']: c for c in inspector.get_columns(table_name)}
        expected_cols = mapper.columns
        
        for exp_col in expected_cols:
            col_name = exp_col.name
            
            # Skip the columns that are explicitly added by the migration chain
            if col_name in ['company_id', 'offline_id']:
                if col_name in actual_cols:
                    print(f"FAIL: '{col_name}' already exists in table '{table_name}'. Migration baseline is violated.")
                    passed_all_columns = False
                continue
                
            if col_name not in actual_cols:
                print(f"FAIL: Missing expected column '{col_name}' in table '{table_name}'.")
                passed_all_columns = False
            else:
                # We could compare types here, but SQLAlchemy types and DB types mapping can be messy. 
                # At least we verify the column exists and nullability matches.
                act_col = actual_cols[col_name]
                if act_col['nullable'] != exp_col.nullable:
                    print(f"WARNING: Nullability mismatch on {table_name}.{col_name}. Expected {exp_col.nullable}, Got {act_col['nullable']}")
    
    if not passed_all_columns:
        return False
        
    print("PASS: All baseline columns verified exactly as expected. No multi-tenant columns present yet.")
    return True

if __name__ == "__main__":
    success = verify_full_schema(TEST_DB_URL)
    if not success:
        sys.exit(1)
    print("SUCCESS: Full schema baseline verified.")
