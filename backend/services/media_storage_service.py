"""Shared database-backed BLOB storage helpers for avatars, logos, and documents."""

from __future__ import annotations

import mimetypes
from typing import Optional, Tuple

from sqlalchemy import inspect, or_
from sqlalchemy.orm import Session

import models


MAX_MEDIA_BYTES = 15 * 1024 * 1024


def ensure_media_table(db: Session) -> None:
    """Ensures `stored_media_blobs` exists on the bound engine without disturbing existing tables."""
    bind = db.get_bind()
    if bind is None:
        return
    try:
        if not inspect(bind).has_table(models.StoredMediaBlob.__tablename__):
            models.StoredMediaBlob.__table__.create(bind=bind, checkfirst=True)
    except Exception:
        pass


def guess_media_type(filename: str, explicit_type: Optional[str] = None) -> str:
    if explicit_type and explicit_type.strip() and explicit_type.strip() != "application/octet-stream":
        return explicit_type.strip()
    guessed, _ = mimetypes.guess_type(filename or "")
    return guessed or "application/octet-stream"


def upsert_media_blob(
    db: Session,
    *,
    media_category: str,
    storage_key: str,
    original_filename: str,
    content_type: Optional[str],
    blob_data: bytes,
    company_id: Optional[int] = None,
    organisation_id: Optional[int] = None,
    user_id: Optional[int] = None,
) -> models.StoredMediaBlob:
    """Inserts or updates a persistent binary media record in `stored_media_blobs`."""
    ensure_media_table(db)
    resolved_type = guess_media_type(original_filename, content_type)
    existing = (
        db.query(models.StoredMediaBlob)
        .filter(models.StoredMediaBlob.storage_key == storage_key)
        .first()
    )
    if existing:
        existing.company_id = company_id
        existing.organisation_id = organisation_id
        existing.user_id = user_id
        existing.media_category = media_category
        existing.original_filename = original_filename
        existing.content_type = resolved_type
        existing.file_size = len(blob_data)
        existing.blob_data = blob_data
        db.flush()
        return existing

    row = models.StoredMediaBlob(
        company_id=company_id,
        organisation_id=organisation_id,
        user_id=user_id,
        media_category=media_category,
        storage_key=storage_key,
        original_filename=original_filename,
        content_type=resolved_type,
        file_size=len(blob_data),
        blob_data=blob_data,
    )
    db.add(row)
    db.flush()
    return row


def get_media_blob(
    db: Session,
    *,
    storage_key: str,
    media_category: Optional[str] = None,
    company_id: Optional[int] = None,
) -> Optional[Tuple[bytes, str, str]]:
    """Fetches `(blob_bytes, content_type, original_filename)` from DB or returns None."""
    ensure_media_table(db)
    q = db.query(models.StoredMediaBlob).filter(models.StoredMediaBlob.storage_key == storage_key)
    if media_category:
        q = q.filter(models.StoredMediaBlob.media_category == media_category)
    if company_id is not None:
        q = q.filter(
            or_(
                models.StoredMediaBlob.company_id == company_id,
                models.StoredMediaBlob.company_id.is_(None),
            )
        )
    row = q.first()
    if not row or not row.blob_data:
        return None
    return (
        bytes(row.blob_data),
        guess_media_type(row.original_filename, row.content_type),
        row.original_filename or storage_key,
    )


def delete_media_blob(
    db: Session,
    *,
    storage_key: str,
    media_category: Optional[str] = None,
    company_id: Optional[int] = None,
) -> bool:
    """Deletes a matching BLOB record if present and returns True if deleted."""
    if not storage_key:
        return False
    ensure_media_table(db)
    q = db.query(models.StoredMediaBlob).filter(models.StoredMediaBlob.storage_key == storage_key)
    if media_category:
        q = q.filter(models.StoredMediaBlob.media_category == media_category)
    if company_id is not None:
        q = q.filter(
            or_(
                models.StoredMediaBlob.company_id == company_id,
                models.StoredMediaBlob.company_id.is_(None),
            )
        )
    row = q.first()
    if not row:
        return False
    db.delete(row)
    db.flush()
    return True


def backfill_disk_media_to_db(db: Session, base_upload_dir: str = "uploads") -> dict[str, int]:
    """Safely migrates legacy disk files into `stored_media_blobs` without overwriting existing DB blobs or deleting disk files."""
    import os
    ensure_media_table(db)
    stats = {"scanned": 0, "migrated": 0, "skipped_existing": 0}
    folder_category_map = {
        os.path.join(base_upload_dir, "avatars"): "avatar",
        os.path.join(base_upload_dir, "logos"): "org_logo",
        os.path.join(base_upload_dir, "company_logos"): "company_logo",
        os.path.join(base_upload_dir, "employee_avatars"): "employee_avatar",
        os.path.join(base_upload_dir, "ledger_attachments"): "ledger_attachment",
        os.path.join(base_upload_dir, "documents"): "document",
    }
    for root_dir, category in folder_category_map.items():
        if not os.path.isdir(root_dir):
            continue
        for walk_root, _, files in os.walk(root_dir):
            for fname in files:
                fpath = os.path.join(walk_root, fname)
                if not os.path.isfile(fpath):
                    continue
                stats["scanned"] += 1
                existing = (
                    db.query(models.StoredMediaBlob.id)
                    .filter(
                        models.StoredMediaBlob.storage_key == fname,
                        models.StoredMediaBlob.media_category == category,
                    )
                    .first()
                )
                if existing:
                    stats["skipped_existing"] += 1
                    continue
                try:
                    with open(fpath, "rb") as fh:
                        raw_bytes = fh.read()
                    if not raw_bytes or len(raw_bytes) > MAX_MEDIA_BYTES:
                        continue
                    upsert_media_blob(
                        db,
                        media_category=category,
                        storage_key=fname,
                        original_filename=fname,
                        content_type=None,
                        blob_data=raw_bytes,
                    )
                    stats["migrated"] += 1
                except Exception:
                    pass
    if stats["migrated"] > 0:
        db.commit()
    return stats
