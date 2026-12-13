from datetime import date
from typing import Annotated, Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field

from .business_accounts import _BALANCE, _RESERVED, check_account
from .ledger import PositiveMinor
from .snap_admin import Admin, audit

router = APIRouter(prefix="/api/v1/admin/business/tax", tags=["snap business"])
NonnegativeMinor = Annotated[int, Field(strict=True, ge=0, le=10**15)]
_FIELDS = "id, account_id, currency, name, base_minor, rate_bp, cadence, due_on, reminder_days"
_PAID = """
    SELECT COALESCE(sum(e.amount_minor), 0)
    FROM snap_business_tax_payment p
    JOIN snap_business_entry e ON e.id = p.entry_id
    WHERE p.tax_id = t.id AND e.voided_at IS NULL
"""


def estimate_tax(base_minor: int, rate_bp: int) -> int:
    return (base_minor * rate_bp + 5000) // 10000


class TaxPlan(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    account_id: UUID
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    name: str = Field(min_length=1, max_length=80)
    base_minor: NonnegativeMinor
    rate_bp: int = Field(strict=True, ge=0, le=10000)
    cadence: Literal["once", "monthly", "quarterly", "yearly"]
    due_on: date
    reminder_days: int | None = Field(default=None, strict=True, ge=0, le=90)


class TaxView(TaxPlan):
    estimated_minor: int
    reserved_minor: int
    paid_minor: str


class TaxList(BaseModel):
    items: list[TaxView]
    has_more: bool


class ReserveTarget(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: NonnegativeMinor


class Payment(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: UUID
    amount_minor: PositiveMinor
    paid_on: date


def tax_row(row) -> TaxPlan:
    return TaxPlan(**dict(zip(TaxPlan.model_fields, row, strict=True)))


def tax_view(plan: TaxPlan, reserved: int = 0, paid: int = 0) -> TaxView:
    return TaxView(
        **plan.model_dump(),
        estimated_minor=estimate_tax(plan.base_minor, plan.rate_bp),
        reserved_minor=reserved,
        paid_minor=str(paid),
    )


def lock_tax(db, tax_id: UUID, admin: UUID) -> tuple[TaxPlan, int]:
    row = db.execute(
        f"SELECT {_FIELDS}, reserved_minor FROM snap_business_tax WHERE id = %s AND created_by = %s FOR UPDATE",
        (tax_id, admin),
    ).fetchone()
    if row is None:
        raise HTTPException(404, "Tax plan not found")
    return tax_row(row[:-1]), row[-1]


def paid_amount(db, tax_id: UUID) -> int:
    return int(
        db.execute(
            f"SELECT ({_PAID}) FROM snap_business_tax t WHERE id = %s",
            (tax_id,),
        ).fetchone()[0]
    )


@router.get("")
def list_taxes(admin: Admin, response: Response, offset: int = 0) -> TaxList:
    response.headers["Cache-Control"] = "no-store"
    if not 0 <= offset <= 2**31 - 1:
        raise HTTPException(422, "Invalid offset")
    with psycopg.connect(connect_timeout=3) as db:
        rows = db.execute(
            f"""
            SELECT {_FIELDS}, reserved_minor, ({_PAID})
            FROM snap_business_tax t WHERE created_by = %s
            ORDER BY due_on DESC, id LIMIT 51 OFFSET %s
            """,
            (admin, offset),
        ).fetchall()
    return TaxList(
        items=[tax_view(tax_row(row[:-2]), row[-2], int(row[-1])) for row in rows[:50]],
        has_more=len(rows) > 50,
    )


@router.post("", status_code=201)
def create_tax(plan: TaxPlan, admin: Admin, response: Response) -> TaxView:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        account = db.execute(
            "SELECT currency FROM snap_business_account WHERE id = %s AND created_by = %s",
            (plan.account_id, admin),
        ).fetchone()
        if account is None:
            raise HTTPException(404, "Business account not found")
        if account[0] != plan.currency:
            raise HTTPException(422, "Tax currency must match the business account")
        saved = db.execute(
            f"""
            INSERT INTO snap_business_tax ({_FIELDS}, created_by)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING RETURNING id
            """,
            (*plan.model_dump().values(), admin),
        ).fetchone()
        if saved is not None:
            audit(db, admin, "business.tax.create", plan.id, {})
            return tax_view(plan)
        try:
            existing, reserved = lock_tax(db, plan.id, admin)
        except HTTPException:
            raise HTTPException(409, "Tax identifier already used") from None
        if existing != plan:
            raise HTTPException(409, "Tax identifier already used")
        response.status_code = 200
        return tax_view(plan, reserved, paid_amount(db, plan.id))


@router.put("/{tax_id}/reserve")
def set_reserve(tax_id: UUID, target: ReserveTarget, admin: Admin) -> TaxView:
    with psycopg.connect(connect_timeout=3) as db:
        plan, reserved = lock_tax(db, tax_id, admin)
        paid = paid_amount(db, tax_id)
        if target.amount_minor == reserved:
            return tax_view(plan, reserved, paid)
        if target.amount_minor > max(
            0, estimate_tax(plan.base_minor, plan.rate_bp) - paid
        ):
            raise HTTPException(409, "Reserve exceeds the unpaid estimate")
        check_account(db, plan.account_id, admin, lock=True)
        if target.amount_minor > reserved:
            available = db.execute(
                f"SELECT ({_BALANCE}) - ({_RESERVED}) FROM snap_business_account a WHERE id = %s",
                (plan.account_id,),
            ).fetchone()[0]
            if target.amount_minor - reserved > available:
                raise HTTPException(409, "Insufficient business account balance")
        db.execute(
            "UPDATE snap_business_tax SET reserved_minor = %s WHERE id = %s",
            (target.amount_minor, tax_id),
        )
        audit(db, admin, "business.tax.reserve", tax_id, {})
        return tax_view(plan, target.amount_minor, paid)


@router.post("/{tax_id}/payments", status_code=201)
def pay_tax(
    tax_id: UUID, payment: Payment, admin: Admin, response: Response
) -> TaxView:
    with psycopg.connect(connect_timeout=3) as db:
        plan, reserved = lock_tax(db, tax_id, admin)
        prior = db.execute(
            """
            SELECT p.tax_id, e.amount_minor, e.booked_on, e.voided_at
            FROM snap_business_tax_payment p JOIN snap_business_entry e ON e.id = p.entry_id
            WHERE p.entry_id = %s
            """,
            (payment.id,),
        ).fetchone()
        paid = paid_amount(db, tax_id)
        if prior is not None:
            if prior != (tax_id, payment.amount_minor, payment.paid_on, None):
                raise HTTPException(409, "Tax payment identifier already used")
            response.status_code = 200
            return tax_view(plan, reserved, paid)
        check_account(db, plan.account_id, admin, lock=True)
        saved = db.execute(
            """
            INSERT INTO snap_business_entry
                (id, kind, currency, amount_minor, booked_on, description, created_by, account_id)
            VALUES (%s, 'tax', %s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING RETURNING id
            """,
            (
                payment.id,
                plan.currency,
                payment.amount_minor,
                payment.paid_on,
                plan.name,
                admin,
                plan.account_id,
            ),
        ).fetchone()
        if saved is None:
            raise HTTPException(409, "Tax payment identifier already used")
        db.execute(
            "INSERT INTO snap_business_tax_payment (entry_id, tax_id, consumed_minor) VALUES (%s, %s, %s)",
            (payment.id, tax_id, min(reserved, payment.amount_minor)),
        )
        remaining = max(0, reserved - payment.amount_minor)
        db.execute(
            "UPDATE snap_business_tax SET reserved_minor = %s WHERE id = %s",
            (remaining, tax_id),
        )
        audit(db, admin, "business.tax.pay", tax_id, {"entry_id": str(payment.id)})
        return tax_view(plan, remaining, paid + payment.amount_minor)
