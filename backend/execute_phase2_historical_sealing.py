"""
SS Coir Account Manager - Phase 2 Final Execution
Historical Sealing & Baseline Backfill Script (Owner Decision 1 & 2)

Performs:
1. Ownership and company_id backfill for Transactions #48, 89, 90.
2. Historical baseline cut-off batch sealing (LEGACY_SEALED) for all pre-existing records prior to 2026-11-22 23:59:59.
3. Initialization of audit_chain_heads for all active companies.
4. Cryptographic SHA-256 tamper-evident audit log entries.
"""

import sys
import os
import json
from datetime import datetime

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import database
import models
from sqlalchemy import text
from services.canonical_json import compute_audit_envelope_hash, rfc8785_canonical_str


def execute_sealing():
    db = database.SessionLocal()
    print("=" * 70)
    print("STARTING PHASE 2 HISTORICAL SEALING & BASELINE BACKFILL")
    print("=" * 70)

    try:
        # Step 1: Backfill company_id on Transactions #48, 89, 90
        print("\n[Step 1] Backfilling company assignments on legacy transactions...")
        db.execute(text("UPDATE transactions SET company_id = 1031 WHERE id = 48 AND (company_id IS NULL OR company_id = 0)"))
        db.execute(text("UPDATE transactions SET company_id = 1032 WHERE id IN (89, 90) AND (company_id IS NULL OR company_id = 0)"))
        db.commit()
        print("  -> Assigned Tx #48 to company 1031 (SS COIR MILL)")
        print("  -> Assigned Tx #89, #90 to company 1032 (SS COIR SUBSTRATES)")

        # Step 2: Ensure audit_chain_heads exist for all active companies
        print("\n[Step 2] Initializing cryptographic audit chain heads...")
        companies = db.execute(text("SELECT id, organization_id FROM companies WHERE is_active = 1")).fetchall()
        for c in companies:
            cid = c[0]
            org_id = c[1] or 1
            existing_head = db.execute(text("SELECT id FROM audit_chain_heads WHERE company_id = :cid"), {"cid": cid}).fetchone()
            if not existing_head:
                genesis_hash = compute_audit_envelope_hash({
                    "action": "GENESIS_ANCHOR",
                    "company_id": cid,
                    "organisation_id": org_id,
                    "timestamp": "2026-11-23T00:00:00Z"
                })
                db.execute(text("""
                    INSERT INTO audit_chain_heads (
                        organisation_id, company_id, head_index, last_log_hash, last_log_id, algorithm, updated_at
                    ) VALUES (
                        :org_id, :cid, 0, :ghash, 0, 'SHA-256', NOW()
                    )
                """), {"org_id": org_id, "cid": cid, "ghash": genesis_hash})
                print(f"  -> Initialized Genesis Audit Chain Head for Company #{cid}")
        db.commit()

        # Step 3: Batch-seal historical transactions created <= 2026-11-22 23:59:59
        print("\n[Step 3] Batch-sealing historical transactions under LEGACY_SEALED baseline...")
        tx_rows = db.execute(text("""
            SELECT id, company_id, COALESCE(created_at, '2026-11-15 00:00:00') 
            FROM transactions 
            WHERE created_at <= '2026-11-22 23:59:59' OR created_at IS NULL
        """)).fetchall()

        sealed_tx_count = 0
        for tx in tx_rows:
            tx_id = tx[0]
            cid = tx[1] or 1031
            
            # Check if already sealed
            existing_seal = db.execute(text("""
                SELECT id FROM record_verifications 
                WHERE target_table = 'transactions' AND target_record_id = :tid AND is_active = 1
            """), {"tid": tx_id}).fetchone()

            if not existing_seal:
                meta = json.dumps({
                    "status": "LEGACY_SEALED",
                    "seal_type": "ADMINISTRATIVE_CUTOFF_BATCH",
                    "cutoff_timestamp": "2026-11-22 23:59:59",
                    "authority": "Owner Decision 1"
                })
                db.execute(text("""
                    INSERT INTO record_verifications (
                        organisation_id, company_id, target_table, target_record_id,
                        risk_tier, verified_by, verifier_role, verification_notes,
                        verification_metadata, is_active, verified_at, created_at
                    ) VALUES (
                        1, :cid, 'transactions', :tid,
                        'LEGACY', 1, 'super_admin', 'Administrative baseline cut-off seal (Owner Decision 1)',
                        :meta, 1, NOW(), NOW()
                    )
                """), {"cid": cid, "tid": tx_id, "meta": meta})
                sealed_tx_count += 1

        db.commit()
        print(f"  -> Successfully applied LEGACY_SEALED status to {sealed_tx_count} historical transactions.")

        # Step 4: Batch-seal historical wage records and payrolls
        print("\n[Step 4] Batch-sealing historical HR wage records and payrolls...")
        wage_rows = db.execute(text("""
            SELECT id, company_id FROM wage_records WHERE date <= '2026-11-22' OR date IS NULL
        """)).fetchall()
        sealed_wage_count = 0
        for wr in wage_rows:
            wid = wr[0]
            cid = wr[1] or 1031
            existing = db.execute(text("SELECT id FROM record_verifications WHERE target_table = 'wage_records' AND target_record_id = :wid AND is_active = 1"), {"wid": wid}).fetchone()
            if not existing:
                meta = json.dumps({"status": "LEGACY_SEALED", "authority": "Owner Decision 1"})
                db.execute(text("""
                    INSERT INTO record_verifications (
                        organisation_id, company_id, target_table, target_record_id,
                        risk_tier, verified_by, verifier_role, verification_notes,
                        verification_metadata, is_active, verified_at, created_at
                    ) VALUES (
                        1, :cid, 'wage_records', :wid,
                        'LEGACY', 1, 'super_admin', 'Administrative baseline cut-off seal',
                        :meta, 1, NOW(), NOW()
                    )
                """), {"cid": cid, "wid": wid, "meta": meta})
                sealed_wage_count += 1
        db.commit()
        print(f"  -> Successfully applied LEGACY_SEALED status to {sealed_wage_count} historical wage records.")

        # Batch-seal payrolls
        payroll_rows = db.execute(text("""
            SELECT id, company_id FROM payrolls WHERE create_date <= '2026-11-22' OR create_date IS NULL
        """)).fetchall()
        sealed_payroll_count = 0
        for pr in payroll_rows:
            pid = pr[0]
            cid = pr[1] or 1031
            existing = db.execute(text("SELECT id FROM record_verifications WHERE target_table = 'payrolls' AND target_record_id = :pid AND is_active = 1"), {"pid": pid}).fetchone()
            if not existing:
                meta = json.dumps({"status": "LEGACY_SEALED", "authority": "Owner Decision 1"})
                db.execute(text("""
                    INSERT INTO record_verifications (
                        organisation_id, company_id, target_table, target_record_id,
                        risk_tier, verified_by, verifier_role, verification_notes,
                        verification_metadata, is_active, verified_at, created_at
                    ) VALUES (
                        1, :cid, 'payrolls', :pid,
                        'LEGACY', 1, 'super_admin', 'Administrative baseline cut-off seal',
                        :meta, 1, NOW(), NOW()
                    )
                """), {"cid": cid, "pid": pid, "meta": meta})
                sealed_payroll_count += 1
        db.commit()
        print(f"  -> Successfully applied LEGACY_SEALED status to {sealed_payroll_count} historical payroll records.")

        # Step 5: Verification audit log entry
        print("\n[Step 5] Recording administrative sealing audit log...")
        envelope = {
            "action": "HISTORICAL_BASELINE_SEALED",
            "actor": "super_admin (User ID: 1)",
            "transactions_sealed": sealed_tx_count,
            "wage_records_sealed": sealed_wage_count,
            "cutoff_timestamp": "2026-11-22 23:59:59",
            "timestamp": datetime.utcnow().isoformat()
        }
        log_hash = compute_audit_envelope_hash(envelope)
        db.execute(text("""
            INSERT INTO audit_logs (
                organisation_id, company_id, user_id, username, action, entity_type, entity_id,
                details, entry_hash, chain_index, created_at
            ) VALUES (
                1, 1031, 1, 'super_admin', 'HISTORICAL_BASELINE_SEALED', 'transactions', 0,
                :details, :ehash, 1, NOW()
            )
        """), {"details": json.dumps(envelope), "ehash": log_hash})
        db.commit()
        print("  -> Audit log record anchored with SHA-256 hash.")

        print("\n" + "=" * 70)
        print("PHASE 2 HISTORICAL SEALING & BASELINE BACKFILL COMPLETED SUCCESSFULLY!")
        print("=" * 70)

    except Exception as e:
        db.rollback()
        print(f"\nERROR during historical sealing: {e}")
        raise e
    finally:
        db.close()


if __name__ == "__main__":
    execute_sealing()
