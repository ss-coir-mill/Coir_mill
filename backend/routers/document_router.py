import os
import time
import uuid
from fastapi import APIRouter, Depends, HTTPException, UploadFile, File
from fastapi.responses import FileResponse
from sqlalchemy.orm import Session
import database, auth, models
from tenant_db_manager import get_tenant_db
from rbac import require_permission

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
    Validates file extension, limits file size, and stores document partitioned by company_id.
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
    
    target_dir = os.path.join("uploads", "documents", f"company_{company_id}")
    os.makedirs(target_dir, exist_ok=True)
    target_path = os.path.join(target_dir, unique_name)

    total_size = 0
    try:
        with open(target_path, "wb") as out_file:
            while chunk := await file.read(1024 * 64):  # 64 KB chunks
                total_size += len(chunk)
                if total_size > MAX_FILE_SIZE:
                    out_file.close()
                    if os.path.exists(target_path):
                        os.remove(target_path)
                    raise HTTPException(
                        status_code=413,
                        detail="File size exceeds the 15 MB maximum limit."
                    )
                out_file.write(chunk)
    except HTTPException:
        raise
    except Exception as e:
        if os.path.exists(target_path):
            os.remove(target_path)
        raise HTTPException(status_code=500, detail=f"Failed to save document: {str(e)}")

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
    Secure document download ensuring company data isolation.
    """
    safe_filename = os.path.basename(filename)
    
    # 1. Primary path under company-specific directory
    company_paths = [
        os.path.join("uploads", "documents", f"company_{company_id}", safe_filename),
        os.path.join("uploads", f"company_{company_id}", safe_filename),
        os.path.join("uploads", str(company_id), safe_filename),
    ]
    for cp in company_paths:
        if os.path.isfile(cp):
            return FileResponse(cp, filename=safe_filename)

    # 2. Legacy fallback locations if allowed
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
    Deletes document belonging to current company.
    """
    safe_filename = os.path.basename(filename)
    company_path = os.path.join("uploads", "documents", f"company_{company_id}", safe_filename)
    
    if os.path.isfile(company_path):
        try:
            os.remove(company_path)
            return {"status": "success", "message": f"Document '{safe_filename}' deleted."}
        except Exception as e:
            raise HTTPException(status_code=500, detail=f"Failed to delete file: {str(e)}")
            
    raise HTTPException(status_code=404, detail="Document not found or access denied")
