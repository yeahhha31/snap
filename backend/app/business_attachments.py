import base64
import hashlib
import unicodedata
from typing import Annotated
from uuid import UUID

import psycopg
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from .business_attachment_storage import (
    delete_attachment,
    read_attachment,
    store_attachment,
)
from .snap_admin import Admin, audit

router = APIRouter(
    prefix="/api/v1/admin/business/entries/{entry_id}/attachments",
    tags=["snap business"],
)
MAX_BYTES = 5 * 1024 * 1024
MAX_BODY = ((MAX_BYTES + 2) // 3) * 4 + 4096
MAX_FILES = 10
_TYPES = {
    "pdf": ("application/pdf", b"%PDF-"),
    "jpg": ("image/jpeg", b"\xff\xd8\xff"),
    "jpeg": ("image/jpeg", b"\xff\xd8\xff"),
    "png": ("image/png", b"\x89PNG\r\n\x1a\n"),
}
_COLUMNS = "id, filename, content_type, size"


class Upload(BaseModel):
    model_config = ConfigDict(extra="forbid")
    filename: str = Field(min_length=1, max_length=160)
    data: str


class Attachment(BaseModel):
    id: UUID
    filename: str
    content_type: str
    size: int


class AttachmentList(BaseModel):
    items: list[Attachment]


class Download(Attachment):
    data: str


async def read_upload(request: Request, _admin: Admin) -> Upload:
    body = bytearray()
    async for chunk in request.stream():
        if len(body) + len(chunk) > MAX_BODY:
            raise HTTPException(413, "Attachment is too large")
        body.extend(chunk)
    try:
        return Upload.model_validate_json(body)
    except ValidationError:
        raise HTTPException(422, "Invalid attachment payload") from None


def decode_upload(upload: Upload) -> tuple[str, bytes]:
    filename = upload.filename
    if filename.strip() != filename or any(
        c in "/\\:" or unicodedata.category(c).startswith("C") for c in filename
    ):
        raise HTTPException(422, "Invalid attachment filename")
    extension = filename.rpartition(".")
    allowed = _TYPES.get(extension[2].lower()) if extension[0] else None
    if allowed is None:
        raise HTTPException(415, "Unsupported attachment type")
    try:
        content = base64.b64decode(upload.data, validate=True)
    except ValueError:
        raise HTTPException(422, "Invalid attachment encoding") from None
    if len(content) > MAX_BYTES:
        raise HTTPException(413, "Attachment is too large")
    content_type, signature = allowed
    if not content.startswith(signature):
        raise HTTPException(415, "Attachment does not match its file type")
    return content_type, content


def active_expense(db, entry_id: UUID, *, write: bool = False) -> None:
    lock = "FOR UPDATE" if write else "FOR SHARE"
    if (
        db.execute(
            f"""
        SELECT id FROM snap_business_entry
        WHERE id = %s AND kind = 'expense' AND voided_at IS NULL {lock}
        """,
            (entry_id,),
        ).fetchone()
        is None
    ):
        raise HTTPException(404, "Active business expense not found")


def object_key(entry_id: UUID, attachment_id: UUID, digest: str) -> str:
    return f"business-expenses/{entry_id}/{attachment_id}/{digest}"


def attachment(row) -> Attachment:
    return Attachment(**dict(zip(Attachment.model_fields, row, strict=True)))


@router.get("")
def list_attachments(
    entry_id: UUID, _admin: Admin, response: Response
) -> AttachmentList:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        active_expense(db, entry_id)
        rows = db.execute(
            f"""
            SELECT {_COLUMNS} FROM snap_business_expense_attachment
            WHERE entry_id = %s AND deleted_at IS NULL ORDER BY created_at, id
            """,
            (entry_id,),
        ).fetchall()
    return AttachmentList(items=[attachment(row) for row in rows])


@router.put("/{attachment_id}", status_code=201)
def attach(
    entry_id: UUID,
    attachment_id: UUID,
    admin: Admin,
    response: Response,
    upload: Annotated[Upload, Depends(read_upload)],
) -> Attachment:
    response.headers["Cache-Control"] = "no-store"
    content_type, content = decode_upload(upload)
    digest = hashlib.sha256(content).hexdigest()
    with psycopg.connect(connect_timeout=3) as db:
        active_expense(db, entry_id, write=True)
        existing = db.execute(
            f"""
            SELECT {_COLUMNS}, sha256, deleted_at FROM snap_business_expense_attachment
            WHERE entry_id = %s AND id = %s
            """,
            (entry_id, attachment_id),
        ).fetchone()
        if existing is not None:
            if existing[1] != upload.filename or existing[-2:] != (digest, None):
                raise HTTPException(409, "Attachment identifier already used")
            response.status_code = 200
            return attachment(existing[:-2])
        count = db.execute(
            """
            SELECT count(*) FROM snap_business_expense_attachment
            WHERE entry_id = %s AND deleted_at IS NULL
            """,
            (entry_id,),
        ).fetchone()[0]
        if count >= MAX_FILES:
            raise HTTPException(409, "Attachment limit reached")
        row = db.execute(
            f"""
            INSERT INTO snap_business_expense_attachment
                (entry_id, id, filename, content_type, size, sha256)
            VALUES (%s, %s, %s, %s, %s, %s) RETURNING {_COLUMNS}
            """,
            (
                entry_id,
                attachment_id,
                upload.filename,
                content_type,
                len(content),
                digest,
            ),
        ).fetchone()
        audit(
            db, admin, "business.attachment.add", entry_id, {"id": str(attachment_id)}
        )
        store_attachment(
            object_key(entry_id, attachment_id, digest), content_type, content
        )
        return attachment(row)


@router.get("/{attachment_id}")
def download(
    entry_id: UUID, attachment_id: UUID, _admin: Admin, response: Response
) -> Download:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        active_expense(db, entry_id)
        row = db.execute(
            f"""
            SELECT {_COLUMNS}, sha256 FROM snap_business_expense_attachment
            WHERE entry_id = %s AND id = %s AND deleted_at IS NULL
            """,
            (entry_id, attachment_id),
        ).fetchone()
        if row is None:
            raise HTTPException(404, "Attachment not found")
        metadata = attachment(row[:-1])
        content = read_attachment(
            object_key(entry_id, attachment_id, row[-1]), metadata.size
        )
    if hashlib.sha256(content).hexdigest() != row[-1]:
        raise HTTPException(503, "Attachment storage unavailable")
    return Download(**metadata.model_dump(), data=base64.b64encode(content).decode())


@router.delete("/{attachment_id}", status_code=204)
def remove(entry_id: UUID, attachment_id: UUID, admin: Admin) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        active_expense(db, entry_id, write=True)
        row = db.execute(
            """
            SELECT sha256, deleted_at FROM snap_business_expense_attachment
            WHERE entry_id = %s AND id = %s
            """,
            (entry_id, attachment_id),
        ).fetchone()
        if row is None:
            return
        digest, deleted_at = row
        if deleted_at is None:
            db.execute(
                """
                UPDATE snap_business_expense_attachment SET deleted_at = now()
                WHERE entry_id = %s AND id = %s
                """,
                (entry_id, attachment_id),
            )
            audit(
                db,
                admin,
                "business.attachment.remove",
                entry_id,
                {"id": str(attachment_id)},
            )
    # A failed storage delete can be retried without making the file visible again.
    delete_attachment(object_key(entry_id, attachment_id, digest))
