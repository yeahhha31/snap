from datetime import UTC, date, datetime
from typing import Annotated, Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .business_reminder_dates import BusinessReminderDates, read_business_reminder_dates
from .ledger import PositiveMinor
from .snap_admin import Admin, audit
from .snap_business import BusinessWindow, PayoutTotals, read_payout_totals

router = APIRouter(prefix="/api/v1/admin/business/payouts", tags=["snap business"])

NonnegativeMinor = Annotated[int, Field(strict=True, ge=0, le=10**15)]
PayoutState = Literal["pending", "processing", "cancelled"]
PayoutStatus = Literal[
    "pending", "processing", "cancelled", "delayed", "partial", "received"
]
_FIELDS = """id, source, period_start, period_end, currency, gross_minor, fee_minor,
 withholding_minor, expected_on, destination"""


class PayoutInput(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    source: str = Field(min_length=1, max_length=120)
    period_start: date
    period_end: date
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    gross_minor: PositiveMinor
    fee_minor: NonnegativeMinor = 0
    withholding_minor: NonnegativeMinor = 0
    expected_on: date | None = None
    destination: str | None = Field(default=None, min_length=1, max_length=120)

    @model_validator(mode="after")
    def valid_payout(self):
        if self.period_end < self.period_start:
            raise ValueError("Invalid payout period")
        if self.fee_minor + self.withholding_minor >= self.gross_minor:
            raise ValueError("Expected payout must be positive")
        return self

    @property
    def net_minor(self) -> int:
        return self.gross_minor - self.fee_minor - self.withholding_minor


class Receipt(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: UUID
    amount_minor: PositiveMinor
    received_on: date
    account_id: UUID | None = None


class PayoutView(PayoutInput):
    state: PayoutState
    status: PayoutStatus
    expected_minor: int
    received_minor: int
    last_received_on: date | None
    overdue: bool


class PayoutWindow(BusinessWindow):
    as_of: date


class PayoutPage(BaseModel):
    items: list[PayoutView]
    totals: list[PayoutTotals]
    has_more: bool
    business_reminders: BusinessReminderDates


class StateChange(BaseModel):
    model_config = ConfigDict(extra="forbid")
    state: Literal["processing", "cancelled"]


def payout_status(
    state: PayoutState, expected: int, received: int, overdue: bool
) -> PayoutStatus:
    if state == "cancelled":
        return "cancelled"
    if received == expected:
        return "received"
    if received > 0:
        return "partial"
    if overdue:
        return "delayed"
    return state


@router.post("/list")
def list_payouts(window: PayoutWindow, _admin: Admin, response: Response) -> PayoutPage:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        rows = db.execute(
            f"""
            SELECT {_FIELDS}, p.state,
                   COALESCE(r.amount, 0), r.last_on
            FROM snap_business_payout p
            LEFT JOIN LATERAL (
                SELECT sum(amount_minor) AS amount, max(received_on) AS last_on
                FROM snap_business_payout_receipt
                WHERE payout_id = p.id
            ) r ON true
            ORDER BY p.period_end DESC, p.created_at DESC, p.id DESC
            LIMIT 51 OFFSET %s
            """,
            (window.offset,),
        ).fetchall()
        totals = read_payout_totals(db, window.since, window.through)
        today = datetime.now(UTC).date()
        if abs((window.as_of - today).days) <= 1:
            today = window.as_of
        reminders = read_business_reminder_dates(db, today)
    items = []
    for row in rows[:50]:
        payout = PayoutInput(
            **dict(zip(PayoutInput.model_fields, row[:-3], strict=True))
        )
        state, received, last_on = row[-3:]
        overdue = (
            state != "cancelled"
            and received < payout.net_minor
            and payout.expected_on is not None
            and payout.expected_on < window.as_of
        )
        items.append(
            PayoutView(
                **payout.model_dump(),
                state=state,
                status=payout_status(state, payout.net_minor, received, overdue),
                expected_minor=payout.net_minor,
                received_minor=received,
                last_received_on=last_on,
                overdue=overdue,
            )
        )
    return PayoutPage(
        items=items,
        totals=totals,
        has_more=len(rows) > 50,
        business_reminders=reminders,
    )


@router.post("", status_code=201)
def record_payout(entry: PayoutInput, admin: Admin) -> PayoutInput:
    with psycopg.connect(connect_timeout=3) as db:
        created = db.execute(
            f"""
            INSERT INTO snap_business_payout ({_FIELDS})
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING RETURNING id
            """,
            (
                entry.id,
                entry.source,
                entry.period_start,
                entry.period_end,
                entry.currency,
                entry.gross_minor,
                entry.fee_minor,
                entry.withholding_minor,
                entry.expected_on,
                entry.destination,
            ),
        ).fetchone()
        if created:
            audit(
                db,
                admin,
                "business.payout.record",
                entry.id,
                {"currency": entry.currency},
            )
        else:
            previous = db.execute(
                f"SELECT {_FIELDS} FROM snap_business_payout WHERE id = %s",
                (entry.id,),
            ).fetchone()
            expected = tuple(entry.model_dump().values())
            if previous != expected:
                raise HTTPException(409, "Payout identifier already used")
    return entry


def lock_payout(db, payout_id: UUID):
    payout = db.execute(
        """
        SELECT state, gross_minor - fee_minor - withholding_minor, currency
        FROM snap_business_payout WHERE id = %s FOR UPDATE
        """,
        (payout_id,),
    ).fetchone()
    if payout is None:
        raise HTTPException(404, "Payout not found")
    received = db.execute(
        "SELECT COALESCE(sum(amount_minor), 0) FROM snap_business_payout_receipt WHERE payout_id = %s",
        (payout_id,),
    ).fetchone()[0]
    return (*payout, received)


@router.post("/{payout_id}/receipts", status_code=201, response_model_exclude_none=True)
def record_receipt(payout_id: UUID, entry: Receipt, admin: Admin) -> Receipt:
    with psycopg.connect(connect_timeout=3) as db:
        state, expected, currency, received = lock_payout(db, payout_id)
        previous = db.execute(
            "SELECT payout_id, amount_minor, received_on, account_id FROM snap_business_payout_receipt WHERE id = %s",
            (entry.id,),
        ).fetchone()
        if previous is not None:
            if previous != (
                payout_id,
                entry.amount_minor,
                entry.received_on,
                entry.account_id,
            ):
                raise HTTPException(409, "Receipt identifier already used")
            return entry
        if state == "cancelled" or entry.amount_minor > expected - received:
            raise HTTPException(409, "Receipt exceeds the open payout")
        if entry.account_id is not None:
            account = db.execute(
                """
                SELECT currency FROM snap_business_account
                WHERE id = %s AND created_by = %s FOR UPDATE
                """,
                (entry.account_id, admin),
            ).fetchone()
            if account is None:
                raise HTTPException(404, "Business account not found")
            if account[0] != currency:
                raise HTTPException(
                    422, "Payout currency must match the business account"
                )
        saved = db.execute(
            """
            INSERT INTO snap_business_payout_receipt
                (id, payout_id, amount_minor, received_on, account_id, account_owner_id, account_currency)
            VALUES (%s, %s, %s, %s, %s, %s, %s) ON CONFLICT (id) DO NOTHING RETURNING id
            """,
            (
                entry.id,
                payout_id,
                entry.amount_minor,
                entry.received_on,
                entry.account_id,
                admin if entry.account_id else None,
                currency if entry.account_id else None,
            ),
        ).fetchone()
        if saved is None:
            raise HTTPException(409, "Receipt identifier already used")
        audit(
            db,
            admin,
            "business.payout.receive",
            payout_id,
            {"receipt_id": str(entry.id)},
        )
    return entry


@router.put("/{payout_id}/state", status_code=204)
def change_state(payout_id: UUID, change: StateChange, admin: Admin) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        state, expected, _, received = lock_payout(db, payout_id)
        if state == change.state:
            return
        if state == "cancelled" or received == expected:
            raise HTTPException(409, "Payout is already closed")
        db.execute(
            "UPDATE snap_business_payout SET state = %s WHERE id = %s",
            (change.state, payout_id),
        )
        audit(db, admin, f"business.payout.{change.state}", payout_id, {})
