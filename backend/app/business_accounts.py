from typing import Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field

from .snap_admin import Admin, audit

router = APIRouter(prefix="/api/v1/admin/business/accounts", tags=["snap business"])
_FIELDS = "id, name, kind, currency, opening_minor"


class Account(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    name: str = Field(min_length=1, max_length=80)
    kind: Literal["bank", "card", "cash", "foreign_currency", "advertising", "reserve"]
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    opening_minor: int = Field(strict=True, ge=-(10**15), le=10**15)


class Accounts(BaseModel):
    items: list[Account]


def account_row(row) -> Account:
    return Account(**dict(zip(Account.model_fields, row, strict=True)))


@router.get("")
def list_accounts(admin: Admin, response: Response) -> Accounts:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        rows = db.execute(
            f"""
            SELECT {_FIELDS} FROM snap_business_account WHERE created_by = %s
            ORDER BY created_at, id
            """,
            (admin,),
        ).fetchall()
    return Accounts(items=[account_row(row) for row in rows])


@router.post("", status_code=201)
def create_account(account: Account, admin: Admin, response: Response) -> Account:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        created = db.execute(
            f"""
            INSERT INTO snap_business_account ({_FIELDS}, created_by)
            VALUES (%s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING RETURNING {_FIELDS}
            """,
            (
                account.id,
                account.name,
                account.kind,
                account.currency,
                account.opening_minor,
                admin,
            ),
        ).fetchone()
        if created is not None:
            audit(
                db, admin, "business.account.create", account.id, {"kind": account.kind}
            )
            return account_row(created)
        previous = db.execute(
            f"SELECT {_FIELDS} FROM snap_business_account WHERE id = %s AND created_by = %s",
            (account.id, admin),
        ).fetchone()
        if previous is None or account_row(previous) != account:
            raise HTTPException(409, "Business account identifier already used")
        response.status_code = 200
        return account
