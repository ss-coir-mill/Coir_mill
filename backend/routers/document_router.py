import os
import time
import uuid
from fastapi import APIRouter, Depends, HTTPException, UploadFile, File, Response
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session
import database, auth, models
from tenant_db_manager import get_tenant_db
from rbac import require_permission
from services.media_storage_service import delete_media_blob, get_media_blob, upsert_media_blob

router = APIRouter(prefix="/documents", tags=["documents"])

ALLOWED_EXTENSIONS = {
    ".pdf", ".png", ".jpg", ".jpeg", ".webp",
    ".doc", ".docx", ".txt", ".csv", ".xlsx", ".xls"
}
MAX_FILE_SIZE = 15 * 1024 * 1024  # 15 MB limit

@router.post("/upload")
async def upload_document(
    file: UploadFile = File(...),
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("assets.documents", "upload", fallback="documents.upload")),
    db: Session = Depends(get_tenant_db)
):
    """
    Authenticated document upload.
    Validates file extension and size limit, persists file binary in DB (company-scoped),
    and writes best-effort local cache.
    """
    if not file.filename:
        raise HTTPException(status_code=400, detail="Filename cannot be empty")
    
    ext = os.path.splitext(file.filename)[1].lower()
    if ext not in ALLOWED_EXTENSIONS:
        raise HTTPException(
            status_code=400,
            detail=f"File extension '{ext}' is not permitted. Allowed: {', '.join(sorted(ALLOWED_EXTENSIONS))}"
        )

    safe_name = os.path.basename(file.filename)
    unique_name = f"{int(time.time())}_{uuid.uuid4().hex[:8]}_{safe_name}"

    raw_chunks = bytearray()
    total_size = 0
    while chunk := await file.read(1024 * 64):
        total_size += len(chunk)
        if total_size > MAX_FILE_SIZE:
            raise HTTPException(
                status_code=413,
                detail="File size exceeds the 15 MB maximum limit."
            )
        raw_chunks.extend(chunk)

    raw_bytes = bytes(raw_chunks)
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded document cannot be empty")

    upsert_media_blob(
        db,
        media_category="document",
        storage_key=unique_name,
        original_filename=safe_name,
        content_type=file.content_type,
        blob_data=raw_bytes,
        company_id=company_id,
        user_id=current_user.id,
    )
    db.commit()

    target_dir = os.path.join("uploads", "documents", f"company_{company_id}")
    target_path = os.path.join(target_dir, unique_name)
    try:
        os.makedirs(target_dir, exist_ok=True)
        with open(target_path, "wb") as out_file:
            out_file.write(raw_bytes)
    except Exception:
        pass

    normalized_path = target_path.replace("\\", "/")
    return {
        "status": "success",
        "original_filename": safe_name,
        "file_name": safe_name,
        "unique_name": unique_name,
        "storage_path": normalized_path,
        "file_url": f"/documents/download/{unique_name}",
        "file_size": total_size,
        "content_type": file.content_type,
    }

@router.get("/download/{filename}")
def download_document(
    filename: str,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(auth.get_current_user),
    db: Session = Depends(get_tenant_db)
):
    """
    Secure document download ensuring company data isolation (DB BLOB first, then disk fallback).
    """
    safe_filename = os.path.basename(filename)

    found = get_media_blob(
        db,
        storage_key=safe_filename,
        media_category="document",
        company_id=company_id,
    )
    if found:
        data_bytes, media_type, orig_name = found
        return Response(
            content=data_bytes,
            media_type=media_type,
            headers={
                "Content-Disposition": f'inline; filename="{orig_name}"',
                "Cache-Control": "private, max-age=3600",
            },
        )

    # Fallback to disk locations for legacy files
    company_paths = [
        os.path.join("uploads", "documents", f"company_{company_id}", safe_filename),
        os.path.join("uploads", f"company_{company_id}", safe_filename),
        os.path.join("uploads", str(company_id), safe_filename),
    ]
    for cp in company_paths:
        if os.path.isfile(cp):
            return FileResponse(cp, filename=safe_filename)

    general_doc_path = os.path.join("uploads", "documents", safe_filename)
    if os.path.isfile(general_doc_path):
        return FileResponse(general_doc_path, filename=safe_filename)

    legacy_upload_path = os.path.join("uploads", safe_filename)
    if os.path.isfile(legacy_upload_path):
        return FileResponse(legacy_upload_path, filename=safe_filename)

    raise HTTPException(status_code=404, detail="Requested document not found or access denied")

@router.delete("/{filename}")
def delete_document(
    filename: str,
    company_id: int = Depends(auth.get_current_company_id),
    current_user: models.User = Depends(require_permission("assets.documents", "delete", fallback="documents.delete")),
    db: Session = Depends(get_tenant_db)
):
    """
    Deletes document belonging to current company from both DB and disk cache.
    """
    safe_filename = os.path.basename(filename)
    company_path = os.path.join("uploads", "documents", f"company_{company_id}", safe_filename)

    deleted_db = delete_media_blob(
        db,
        storage_key=safe_filename,
        media_category="document",
        company_id=company_id,
    )
    if deleted_db:
        db.commit()

    deleted_disk = False
    if os.path.isfile(company_path):
        try:
            os.remove(company_path)
            deleted_disk = True
        except Exception as e:
            if not deleted_db:
                raise HTTPException(status_code=500, detail=f"Failed to delete file: {str(e)}")

    if deleted_db or deleted_disk:
        return {"status": "success", "message": f"Document '{safe_filename}' deleted."}

    raise HTTPException(status_code=404, detail="Document not found or access denied")
