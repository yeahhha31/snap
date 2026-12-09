from typing import Annotated, Any
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Request
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, ValidationError
from starlette.concurrency import run_in_threadpool

from .ledger import Owner

router = APIRouter(prefix="/api/v1/device-sync", tags=["device sync"])
MAX_BYTES = 5 * 1024 * 1024
MAX_RETAINED_VERSIONS = 20
Revision = Annotated[int, Field(strict=True, ge=0, le=2**53 - 2)]


class DeviceLedger(BaseModel):
    model_config = ConfigDict(extra="forbid")

    synced_at: AwareDatetime
    accounts: list[dict[str, Any]]
    operations: list[dict[str, Any]]
    payments: list[dict[str, Any]] = Field(default_factory=list)
    debts: list[dict[str, Any]] = Field(default_factory=list)
    income_sources: list[dict[str, Any]] = Field(default_factory=list)


class DeviceUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    base_revision: Revision
    snapshot: DeviceLedger


class DeviceVersion(BaseModel):
    revision: int
    snapshot: dict[str, Any] | None = None


def current_version(db: psycopg.Connection, user_id) -> DeviceVersion:
    row = db.execute(
        """
        SELECT revision, snapshot FROM device_ledger_version
        WHERE user_id = %s ORDER BY revision DESC LIMIT 1
        """,
        (user_id,),
    ).fetchone()
    return (
        DeviceVersion(revision=row[0], snapshot=row[1])
        if row
        else DeviceVersion(revision=0)
    )


@router.get("/{account_id}")
def get_device_ledger(account_id: UUID, owner: Owner) -> DeviceVersion:
    if account_id != owner.id:
        raise HTTPException(403, "Device ledger belongs to a different account")
    with psycopg.connect(connect_timeout=3) as db:
        return current_version(db, owner.id)


def write_version(user_id, payload: DeviceUpdate) -> DeviceVersion:
    snapshot = payload.snapshot.model_dump(mode="json", exclude_unset=True)
    with psycopg.connect(connect_timeout=3) as db:
        db.execute(
            "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
            (f"snap-device-sync:{user_id}",),
        )
        current = current_version(db, user_id)
        if current.snapshot == snapshot:
            return current
        if (current.snapshot or {}).get(
            "income_sources"
        ) and "income_sources" not in snapshot:
            raise HTTPException(
                409, "Update Snap before replacing a ledger with income sources"
            )
        if current.revision != payload.base_revision:
            raise HTTPException(409, "Device ledger changed on another device")
        revision = current.revision + 1
        db.execute(
            "INSERT INTO device_ledger_version (user_id, revision, snapshot) VALUES (%s, %s, %s)",
            (user_id, revision, Jsonb(snapshot)),
        )
        db.execute(
            "DELETE FROM device_ledger_version WHERE user_id = %s AND revision <= %s",
            (user_id, revision - MAX_RETAINED_VERSIONS),
        )
        return DeviceVersion(revision=revision, snapshot=snapshot)


@router.put("/{account_id}")
async def put_device_ledger(
    request: Request, account_id: UUID, owner: Owner
) -> DeviceVersion:
    if account_id != owner.id:
        raise HTTPException(403, "Device ledger belongs to a different account")
    body = bytearray()
    async for chunk in request.stream():
        if len(body) + len(chunk) > MAX_BYTES:
            raise HTTPException(413, "Device ledger exceeds the upload limit")
        body.extend(chunk)
    try:
        payload = DeviceUpdate.model_validate_json(body)
    except ValidationError as exc:
        raise HTTPException(422, "Invalid device ledger") from exc
    return await run_in_threadpool(write_version, owner.id, payload)
