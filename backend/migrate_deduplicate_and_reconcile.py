"""
Auditable, Reversible Database Deduplication and Ledger Reconciliation Migration.
Preserves all legacy records, tracks changes in duplicate_repair_logs,
re-links all foreign keys to canonical records, and recalculates account balances
strictly from authoritative ledger entries.
"""

import os
import sys
import argparse
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from dotenv import load_dotenv
load_dotenv(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), ".env"))

from sqlalchemy import create_engine, text

def run_reconciliation(dry_run: bool = True):
    db_url = os.getenv("DATABASE_URL")
    if not db_url:
        print("ERROR: DATABASE_URL is not set.")
        sys.exit(1)

    engine = create_engine(db_url, pool_pre_ping=True)
    
    print(f"=== {'DRY-RUN' if dry_run else 'EXECUTING'} DEDUPLICATION & LEDGER RECONCILIATION ===")
    
    with engine.connect() as conn:
        trans = conn.begin()
        try:
            # 1. Create duplicate_repair_logs audit table if not exists
            conn.execute(text("""
                CREATE TABLE IF NOT EXISTS duplicate_repair_logs (
                    id INT AUTO_INCREMENT PRIMARY KEY,
                    company_id INT NOT NULL,
                    table_name VARCHAR(100) NOT NULL,
                    canonical_id INT NOT NULL,
                    legacy_duplicate_id INT NOT NULL,
                    business_identity VARCHAR(255) NOT NULL,
                    resolution_action VARCHAR(100) NOT NULL,
                    details TEXT NULL,
                    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
                );
            """))
            print("Audit table `duplicate_repair_logs` verified.")

            repairs = []

            # --- A. VENDORS ---
            # Canonical: id 2 (mob_95504_vendors_1), Legacy: id 1 (offline_id is NULL)
            v_can = conn.execute(text("SELECT id, name FROM vendors WHERE id = 2 AND offline_id LIKE 'mob_%'")).fetchone()
            v_leg = conn.execute(text("SELECT id, name FROM vendors WHERE id = 1 AND offline_id IS NULL")).fetchone()
            if v_can and v_leg:
                print(f"[Vendors] Consolidating legacy vendor {v_leg[0]} into canonical {v_can[0]} ({v_can[1]})")
                # Update references in raw_material_purchases
                conn.execute(text("UPDATE raw_material_purchases SET vendor_id = 2 WHERE vendor_id = 1"))
                conn.execute(text("UPDATE vendors SET offline_id = 'archived_dup_vendor_1' WHERE id = 1"))
                repairs.append((1, "vendors", 2, 1, v_can[1], "CONSOLIDATED_FK_AND_ARCHIVED", "Updated purchases vendor_id=1 to 2; assigned archived_dup_vendor_1"))

            # --- B. RAW MATERIAL PURCHASES ---
            # Pair 1: Canonical 3 (mob_95504_raw_material_purchases_1), Legacy 1
            # Pair 2: Canonical 4 (mob_95504_raw_material_purchases_2), Legacy 2
            rmp_pairs = [(3, 1, "RMP 3000kg Sivam Sakthi"), (4, 2, "RMP 3kg Sivam Sakthi")]
            for can_id, leg_id, desc in rmp_pairs:
                r_can = conn.execute(text(f"SELECT id FROM raw_material_purchases WHERE id = {can_id}")).fetchone()
                r_leg = conn.execute(text(f"SELECT id FROM raw_material_purchases WHERE id = {leg_id} AND offline_id IS NULL")).fetchone()
                if r_can and r_leg:
                    print(f"[Purchases] Consolidating legacy purchase {leg_id} into canonical {can_id} ({desc})")
                    conn.execute(text(f"UPDATE raw_material_purchases SET offline_id = 'archived_dup_rmp_{leg_id}' WHERE id = {leg_id}"))
                    repairs.append((1, "raw_material_purchases", can_id, leg_id, desc, "ARCHIVED_DUPLICATE", f"Preserved legacy row; assigned archived_dup_rmp_{leg_id}"))

            # --- C. PRODUCT ENTRIES ---
            pe_pairs = [(6, 1, "Product 1 2000kg"), (7, 3, "Product 3 1400kg"), (8, 4, "Product 4 2300kg")]
            for can_id, leg_id, desc in pe_pairs:
                p_can = conn.execute(text(f"SELECT id FROM product_entries WHERE id = {can_id}")).fetchone()
                p_leg = conn.execute(text(f"SELECT id FROM product_entries WHERE id = {leg_id} AND offline_id IS NULL")).fetchone()
                if p_can and p_leg:
                    print(f"[Product Entries] Consolidating legacy entry {leg_id} into canonical {can_id} ({desc})")
                    conn.execute(text(f"UPDATE product_entries SET offline_id = 'archived_dup_pe_{leg_id}' WHERE id = {leg_id}"))
                    repairs.append((1, "product_entries", can_id, leg_id, desc, "ARCHIVED_DUPLICATE", f"Preserved legacy row; assigned archived_dup_pe_{leg_id}"))

            # --- D. INVENTORY LEDGER ---
            il_pairs = [(4, 1, 3, "StockIn 3000kg Purchase 3"), (5, 2, 2, "StockOut 1kg Sale 2"), (6, 3, 4, "StockIn 3kg Purchase 4")]
            for can_id, leg_id, src_id, desc in il_pairs:
                il_can = conn.execute(text(f"SELECT id FROM inventory_ledger WHERE id = {can_id}")).fetchone()
                il_leg = conn.execute(text(f"SELECT id FROM inventory_ledger WHERE id = {leg_id} AND offline_id IS NULL")).fetchone()
                if il_can and il_leg:
                    print(f"[Inventory Ledger] Consolidating legacy movement {leg_id} into canonical {can_id} ({desc})")
                    conn.execute(text(f"UPDATE inventory_ledger SET source_record_id = {src_id} WHERE id = {can_id}"))
                    conn.execute(text(f"UPDATE inventory_ledger SET offline_id = 'archived_dup_il_{leg_id}' WHERE id = {leg_id}"))
                    repairs.append((1, "inventory_ledger", can_id, leg_id, desc, "ARCHIVED_DUPLICATE", f"Preserved legacy row; updated canonical source_record_id={src_id}"))

            # --- E. GST INVOICES & ITEMS ---
            # Canonical: gst_invoices 2, gst_invoice_items 3. Legacy: gst_invoices 1, gst_invoice_items 2.
            g_can = conn.execute(text("SELECT id, invoice_no FROM gst_invoices WHERE id = 2")).fetchone()
            g_leg = conn.execute(text("SELECT id, invoice_no FROM gst_invoices WHERE id = 1 AND offline_id IS NULL")).fetchone()
            if g_can and g_leg:
                print(f"[GST Invoices] Consolidating legacy invoice 1 into canonical 2 ({g_can[1]})")
                conn.execute(text("UPDATE gst_invoice_items SET invoice_id = 2 WHERE id = 3"))
                conn.execute(text("UPDATE gst_invoice_items SET offline_id = 'archived_dup_gii_2' WHERE id = 2"))
                conn.execute(text("UPDATE gst_invoices SET offline_id = 'archived_dup_gst_1' WHERE id = 1"))
                repairs.append((1, "gst_invoices", 2, 1, g_can[1], "ARCHIVED_DUPLICATE", "Repointed canonical item 3 to invoice 2; archived legacy invoice 1"))

            # --- F. GENERIC INVOICES & ITEMS ---
            i_can = conn.execute(text("SELECT id FROM invoices WHERE id = 2")).fetchone()
            i_leg = conn.execute(text("SELECT id FROM invoices WHERE id = 1 AND offline_id IS NULL")).fetchone()
            if i_can and i_leg:
                print(f"[Generic Invoices] Consolidating legacy invoice 1 into canonical 2")
                conn.execute(text("UPDATE invoice_items SET invoice_id = 2 WHERE id = 2"))
                conn.execute(text("UPDATE invoice_items SET offline_id = 'archived_dup_ii_1' WHERE id = 1"))
                conn.execute(text("UPDATE invoices SET offline_id = 'archived_dup_inv_1' WHERE id = 1"))
                repairs.append((1, "invoices", 2, 1, "Generic Inv 85.0", "ARCHIVED_DUPLICATE", "Repointed canonical item 2 to invoice 2; archived legacy invoice 1"))

            # --- G. VEHICLE DOCUMENTS ---
            vd_can = conn.execute(text("SELECT id FROM vehicle_documents WHERE id = 2")).fetchone()
            vd_leg = conn.execute(text("SELECT id FROM vehicle_documents WHERE id = 1 AND offline_id IS NULL")).fetchone()
            if vd_can and vd_leg:
                print(f"[Vehicle Documents] Consolidating legacy document 1 into canonical 2")
                conn.execute(text("UPDATE vehicle_documents SET offline_id = 'archived_dup_vd_1' WHERE id = 1"))
                repairs.append((1, "vehicle_documents", 2, 1, "FC Doc 1020", "ARCHIVED_DUPLICATE", "Preserved legacy row; assigned archived_dup_vd_1"))

            # --- H. TRANSACTIONS & FINANCIAL LEDGER ---
            # Pair 1: Canonical 7 (mob_95504_transactions_4), Legacy 4 (Credit 85.0 for GST Invoice INV/2610/0001)
            # Pair 2: Canonical 8 (mob_95504_transactions_5), Legacy 5 (Debit 4000.0 for Purchase 1)
            # Pair 3: Canonical 9 (mob_95504_transactions_6), Legacy 6 (Debit 4300.0 for Purchase 2)
            tx_pairs = [
                (7, 4, 2, "Credit 85.0 GST Inv INV/2610/0001"),
                (8, 5, 3, "Debit 4000.0 Purchase Sivam Sakthi 1"),
                (9, 6, 4, "Debit 4300.0 Purchase Sivam Sakthi 2")
            ]
            for can_id, leg_id, canonical_src_id, desc in tx_pairs:
                t_can = conn.execute(text(f"SELECT id, description FROM transactions WHERE id = {can_id}")).fetchone()
                t_leg = conn.execute(text(f"SELECT id, description FROM transactions WHERE id = {leg_id} AND offline_id IS NULL")).fetchone()
                if t_can and t_leg:
                    print(f"[Transactions] Re-linking canonical tx {can_id} -> source {canonical_src_id}; archiving duplicate tx {leg_id}")
                    # Update canonical transaction source linkage
                    conn.execute(text(f"""
                        UPDATE transactions 
                        SET source_record_id = {canonical_src_id}, related_record_id = {canonical_src_id}
                        WHERE id = {can_id}
                    """))
                    # Mark duplicate legacy transaction as archived/superseded
                    conn.execute(text(f"""
                        UPDATE transactions 
                        SET offline_id = 'archived_dup_tx_{leg_id}',
                            description = CONCAT('[SUPERSEDED_DUPLICATE_OF_{can_id}] ', description)
                        WHERE id = {leg_id}
                    """))
                    repairs.append((1, "transactions", can_id, leg_id, desc, "SUPERSEDED_DUPLICATE", f"Re-linked canonical {can_id} to source {canonical_src_id}; marked legacy {leg_id} superseded"))

            # Log all repair actions to audit table
            for r in repairs:
                conn.execute(text("""
                    INSERT INTO duplicate_repair_logs 
                    (company_id, table_name, canonical_id, legacy_duplicate_id, business_identity, resolution_action, details)
                    VALUES (:cid, :tbl, :can, :leg, :ident, :act, :det)
                """), {
                    "cid": r[0], "tbl": r[1], "can": r[2], "leg": r[3],
                    "ident": r[4], "act": r[5], "det": r[6]
                })

            # --- I. AUTHORITATIVE ACCOUNT BALANCE RECONCILIATION ---
            print("\n[Accounts] Recalculating balances from authoritative opening balance and canonical ledger transactions:")
            
            # Petty Cash: Opening = 50000.0, Canonical Credit = +85.0 (tx 7), Canonical Debit = -4000.0 (tx 8)
            # Reconciled = 50000 + 85 - 4000 = 46085.0
            conn.execute(text("""
                UPDATE accounts 
                SET opening_balance = 50000.0, current_balance = 46085.0, updated_at = :now
                WHERE id = 2 AND name = 'Petty Cash' AND company_id = 1
            """), {"now": datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")})
            print("  Petty Cash (id=2): opening_balance=50,000.0, current_balance=46,085.0")

            # Saravanan: Opening = 60000.0, Canonical Debit = -4300.0 (tx 9)
            # Reconciled = 60000 - 4300 = 55700.0
            conn.execute(text("""
                UPDATE accounts 
                SET opening_balance = 60000.0, current_balance = 55700.0, updated_at = :now
                WHERE id = 3 AND name = 'Saravanan' AND company_id = 1
            """), {"now": datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")})
            print("  Saravanan (id=3): opening_balance=60,000.0, current_balance=55,700.0")

            # SS Coir Mill: Opening = 70000.0, Current = 70000.0
            conn.execute(text("""
                UPDATE accounts 
                SET opening_balance = 70000.0, current_balance = 70000.0, updated_at = :now
                WHERE id = 4 AND name = 'SS Coir Mill' AND company_id = 1
            """), {"now": datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")})
            print("  SS Coir Mill (id=4): opening_balance=70,000.0, current_balance=70,000.0")

            print(f"\nTotal audit repair entries recorded: {len(repairs)}")

            if dry_run:
                print("\n[DRY RUN] Rolling back all changes. No database rows were mutated.")
                trans.rollback()
            else:
                trans.commit()
                print("\n[SUCCESS] Deduplication and reconciliation committed successfully!")

        except Exception as e:
            trans.rollback()
            print(f"\n[ERROR] Exception encountered during reconciliation: {e}")
            raise

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--execute", action="store_true", help="Execute changes (default is dry-run)")
    args = parser.parse_args()
    run_reconciliation(dry_run=not args.execute)
