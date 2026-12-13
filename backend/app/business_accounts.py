from typing import Literal
from uuid import UUID, uuid4

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .ledger import PositiveMinor
from .snap_admin import Admin, audit

router = APIRouter(prefix="/api/v1/admin/business/accounts", tags=["snap business"])
_FIELDS = "id, name, kind, currency, opening_minor"
_BALANCE = """
    a.opening_minor
    + COALESCE((SELECT sum(received_minor) FROM snap_business_transfer
                WHERE destination_id = a.id), 0)
    - COALESCE((SELECT sum(amount_minor) FROM snap_business_transfer
                WHERE source_id = a.id), 0)
    + COALESCE((SELECT sum(CASE WHEN kind = 'revenue' THEN amount_minor ELSE -amount_minor END)
                FROM snap_business_entry WHERE account_id = a.id AND voided_at IS NULL), 0)
    + COALESCE((SELECT sum(amount_minor) FROM snap_business_payout_receipt
                WHERE account_id = a.id), 0)
"""
_RESERVED = """
    COALESCE((SELECT sum(amount_minor) FROM snap_business_account_reserve
              WHERE account_id = a.id AND released_at IS NULL), 0)
    + COALESCE((SELECT sum(reserved_minor) FROM snap_business_tax
                WHERE account_id = a.id AND reserved_minor > 0), 0)
"""
_TRANSFER_FIELDS = "id, source_id, destination_id, amount_minor, received_minor, fee_minor, carrying_minor"


class Account(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    name: str = Field(min_length=1, max_length=80)
    kind: Literal["bank", "card", "cash", "foreign_currency", "advertising", "reserve"]
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    opening_minor: int = Field(strict=True, ge=-(10**15), le=10**15)


class AccountBalance(Account):
    balance_minor: str
    reserved_minor: str
    available_minor: str


class Accounts(BaseModel):
    items: list[AccountBalance]


class Reserve(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    amount_minor: PositiveMinor
    name: str = Field(min_length=1, max_length=80)


class Reserves(BaseModel):
    items: list[Reserve]


class Transfer(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: UUID
    source_id: UUID
    destination_id: UUID
    amount_minor: PositiveMinor
    received_minor: PositiveMinor
    fee_minor: int = Field(default=0, strict=True, ge=0, le=10**15)
    carrying_minor: PositiveMinor | None = None

    @model_validator(mode="after")
    def distinct_accounts(self):
        if self.source_id == self.destination_id:
            raise ValueError("Choose different business accounts")
        return self


def account_row(row) -> Account:
    return Account(**dict(zip(Account.model_fields, row, strict=True)))


@router.get("")
def list_accounts(admin: Admin, response: Response) -> Accounts:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        rows = db.execute(
            f"""
            SELECT {_FIELDS}, ({_BALANCE}), ({_RESERVED}) FROM snap_business_account a
            WHERE created_by = %s ORDER BY created_at, id
            """,
            (admin,),
        ).fetchall()
    return Accounts(
        items=[
            AccountBalance(
                **account_row(row[:-2]).model_dump(),
                balance_minor=str(row[-2]),
                reserved_minor=str(row[-1]),
                available_minor=str(row[-2] - row[-1]),
            )
            for row in rows
        ]
    )


@router.post("", status_code=201)
def create_account(account: Account, admin: Admin, response: Response) -> Account:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        created = db.execute(
            f"""
            INSERT INTO snap_business_account ({_FIELDS}, created_by)
            VALUES (%s, %s, %s, %s, %s, %s)
            ON CONFLICT DO NOTHING RETURNING {_FIELDS}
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


def existing_transfer(db, transfer: Transfer, admin: UUID) -> Transfer | None:
    row = db.execute(
        f"SELECT {_TRANSFER_FIELDS}, created_by FROM snap_business_transfer WHERE id = %s",
        (transfer.id,),
    ).fetchone()
    if row is None:
        return None
    existing = Transfer(**dict(zip(Transfer.model_fields, row[:-1], strict=True)))
    if row[-1] != admin or existing != transfer:
        raise HTTPException(409, "Business transfer identifier already used")
    return existing


@router.post("/transfers", status_code=201, response_model_exclude_defaults=True)
def record_transfer(transfer: Transfer, admin: Admin, response: Response) -> Transfer:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        # Lock both accounts in one consistent order, including for opposing transfers.
        accounts = dict(
            db.execute(
                """
            SELECT id, currency FROM snap_business_account
            WHERE id IN (%s, %s) AND created_by = %s ORDER BY id FOR UPDATE
            """,
                (transfer.source_id, transfer.destination_id, admin),
            ).fetchall()
        )
        if len(accounts) != 2:
            raise HTTPException(404, "Business account not found")
        if existing_transfer(db, transfer, admin) is not None:
            response.status_code = 200
            return transfer
        same_currency = (
            accounts[transfer.source_id] == accounts[transfer.destination_id]
        )
        if same_currency and transfer.amount_minor != transfer.received_minor:
            raise HTTPException(422, "Amounts must match in the same currency")
        if same_currency and transfer.carrying_minor is not None:
            raise HTTPException(422, "Carrying value requires different currencies")
        # A separate statement sees commits made while this transfer waited for the lock.
        available = db.execute(
            f"SELECT ({_BALANCE}) - ({_RESERVED}) FROM snap_business_account a WHERE id = %s",
            (transfer.source_id,),
        ).fetchone()[0]
        if available < transfer.amount_minor + transfer.fee_minor:
            raise HTTPException(409, "Insufficient business account balance")
        inserted = db.execute(
            f"""
            INSERT INTO snap_business_transfer ({_TRANSFER_FIELDS}, created_by)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING RETURNING id
            """,
            (
                transfer.id,
                transfer.source_id,
                transfer.destination_id,
                transfer.amount_minor,
                transfer.received_minor,
                transfer.fee_minor,
                transfer.carrying_minor,
                admin,
            ),
        ).fetchone()
        if inserted is None:
            existing_transfer(db, transfer, admin)
            response.status_code = 200
        else:
            fee_entry_id = None
            if transfer.fee_minor:
                fee_entry_id = uuid4()
                db.execute(
                    """
                    INSERT INTO snap_business_entry
                        (id, kind, currency, amount_minor, booked_on, description,
                         expense_category, created_by, account_id, transfer_fee_id)
                    VALUES (%s, 'expense', %s, %s, CURRENT_DATE, 'Bank transfer fee',
                            'bank_fees', %s, %s, %s)
                    """,
                    (
                        fee_entry_id,
                        accounts[transfer.source_id],
                        transfer.fee_minor,
                        admin,
                        transfer.source_id,
                        transfer.id,
                    ),
                )
            audit(
                db,
                admin,
                "business.transfer.record",
                transfer.id,
                {
                    "exchange": not same_currency,
                    **({"fee_entry_id": str(fee_entry_id)} if fee_entry_id else {}),
                },
            )
        return transfer


def check_account(db, account_id: UUID, admin: UUID, *, lock: bool = False) -> None:
    suffix = "FOR UPDATE" if lock else ""
    if (
        db.execute(
            f"SELECT id FROM snap_business_account WHERE id = %s AND created_by = %s {suffix}",
            (account_id, admin),
        ).fetchone()
        is None
    ):
        raise HTTPException(404, "Business account not found")


@router.get("/{account_id}/reserves")
def list_reserves(account_id: UUID, admin: Admin, response: Response) -> Reserves:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        check_account(db, account_id, admin)
        rows = db.execute(
            """
            SELECT id, amount_minor, name FROM snap_business_account_reserve
            WHERE account_id = %s AND released_at IS NULL ORDER BY created_at, id
            """,
            (account_id,),
        ).fetchall()
    return Reserves(
        items=[
            Reserve(id=id_, amount_minor=amount, name=name)
            for id_, amount, name in rows
        ]
    )


@router.put("/{account_id}/reserves/{reserve_id}", status_code=201)
def create_reserve(
    account_id: UUID,
    reserve_id: UUID,
    reserve: Reserve,
    admin: Admin,
    response: Response,
) -> Reserve:
    response.headers["Cache-Control"] = "no-store"
    if reserve_id != reserve.id:
        raise HTTPException(422, "Reserve identifier must match the request path")
    with psycopg.connect(connect_timeout=3) as db:
        check_account(db, account_id, admin, lock=True)
        existing = db.execute(
            """
            SELECT account_id, amount_minor, name, released_at FROM snap_business_account_reserve
            WHERE id = %s
            """,
            (reserve_id,),
        ).fetchone()
        if existing is not None:
            if existing != (account_id, reserve.amount_minor, reserve.name, None):
                raise HTTPException(409, "Business reserve identifier already used")
            response.status_code = 200
            return reserve
        available = db.execute(
            f"SELECT ({_BALANCE}) - ({_RESERVED}) FROM snap_business_account a WHERE id = %s",
            (account_id,),
        ).fetchone()[0]
        if reserve.amount_minor > available:
            raise HTTPException(409, "Insufficient business account balance")
        saved = db.execute(
            """
            INSERT INTO snap_business_account_reserve (id, account_id, amount_minor, name)
            VALUES (%s, %s, %s, %s) ON CONFLICT (id) DO NOTHING RETURNING id
            """,
            (reserve_id, account_id, reserve.amount_minor, reserve.name),
        ).fetchone()
        if saved is None:
            raise HTTPException(409, "Business reserve identifier already used")
        audit(
            db,
            admin,
            "business.reserve.create",
            reserve_id,
            {"account_id": str(account_id)},
        )
    return reserve


@router.delete("/{account_id}/reserves/{reserve_id}", status_code=204)
def release_reserve(account_id: UUID, reserve_id: UUID, admin: Admin) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        check_account(db, account_id, admin, lock=True)
        released = db.execute(
            """
            UPDATE snap_business_account_reserve SET released_at = now()
            WHERE account_id = %s AND id = %s AND released_at IS NULL RETURNING id
            """,
            (account_id, reserve_id),
        ).fetchone()
        if released is not None:
            audit(
                db,
                admin,
                "business.reserve.release",
                reserve_id,
                {"account_id": str(account_id)},
            )
