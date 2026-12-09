from datetime import date
from typing import Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .ledger import PositiveMinor
from .snap_admin import Admin, audit

router = APIRouter(prefix="/api/v1/admin/business", tags=["snap business"])

EntryKind = Literal["revenue", "expense", "tax"]
_FIELDS = "id, kind, currency, amount_minor, booked_on, description"
_PAGE_SIZE = 50


class BusinessEntry(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    kind: EntryKind
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    amount_minor: PositiveMinor
    booked_on: date
    description: str = Field(min_length=1, max_length=160)


class BusinessWindow(BaseModel):
    model_config = ConfigDict(extra="forbid")

    since: date
    through: date
    offset: int = Field(default=0, ge=0, le=2**31 - 1)

    @model_validator(mode="after")
    def ordered(self):
        if self.through < self.since:
            raise ValueError("Invalid reporting period")
        return self


class CurrencyTotals(BaseModel):
    currency: str
    revenue: str
    expenses: str
    taxes: str
    profit: str


class BusinessOverview(BaseModel):
    items: list[BusinessEntry]
    totals: list[CurrencyTotals]
    has_more: bool


def entry_row(row) -> BusinessEntry:
    return BusinessEntry(**dict(zip(BusinessEntry.model_fields, row, strict=True)))


@router.post("/overview")
def business_overview(
    window: BusinessWindow, _admin: Admin, response: Response
) -> BusinessOverview:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        totals = db.execute(
            """
            SELECT currency,
                   COALESCE(sum(amount_minor) FILTER (WHERE kind = 'revenue'), 0),
                   COALESCE(sum(amount_minor) FILTER (WHERE kind = 'expense'), 0),
                   COALESCE(sum(amount_minor) FILTER (WHERE kind = 'tax'), 0)
            FROM snap_business_entry
            WHERE voided_at IS NULL AND booked_on BETWEEN %s AND %s
            GROUP BY currency ORDER BY currency
            """,
            (window.since, window.through),
        ).fetchall()
        entries = db.execute(
            f"""
            SELECT {_FIELDS} FROM snap_business_entry
            WHERE voided_at IS NULL AND booked_on BETWEEN %s AND %s
            ORDER BY booked_on DESC, created_at DESC, id DESC
            LIMIT %s OFFSET %s
            """,
            (window.since, window.through, _PAGE_SIZE + 1, window.offset),
        ).fetchall()

    return BusinessOverview(
        items=[entry_row(row) for row in entries[:_PAGE_SIZE]],
        totals=[
            CurrencyTotals(
                currency=currency,
                revenue=str(revenue),
                expenses=str(expenses),
                taxes=str(taxes),
                profit=str(revenue - expenses - taxes),
            )
            for currency, revenue, expenses, taxes in totals
        ],
        has_more=len(entries) > _PAGE_SIZE,
    )


@router.post("/entries", status_code=201)
def record_business_entry(
    entry: BusinessEntry, admin: Admin, response: Response
) -> BusinessEntry:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            f"""
            INSERT INTO snap_business_entry
                (id, kind, currency, amount_minor, booked_on, description, created_by)
            VALUES (%s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING
            RETURNING {_FIELDS}
            """,
            (
                entry.id,
                entry.kind,
                entry.currency,
                entry.amount_minor,
                entry.booked_on,
                entry.description,
                admin,
            ),
        ).fetchone()
        if row is not None:
            audit(db, admin, "business.record", entry.id, {"kind": entry.kind})
            return entry_row(row)
        previous = db.execute(
            f"SELECT {_FIELDS}, voided_at FROM snap_business_entry WHERE id = %s",
            (entry.id,),
        ).fetchone()
        if (
            previous is None
            or previous[-1] is not None
            or entry_row(previous[:-1]) != entry
        ):
            raise HTTPException(409, "Business entry identifier already used")
        return entry


@router.delete("/entries/{entry_id}", status_code=204)
def void_business_entry(entry_id: UUID, admin: Admin) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        updated = db.execute(
            """
            UPDATE snap_business_entry SET voided_at = now()
            WHERE id = %s AND voided_at IS NULL RETURNING kind
            """,
            (entry_id,),
        ).fetchone()
        if updated is not None:
            audit(db, admin, "business.void", entry_id, {"kind": updated[0]})
        elif (
            db.execute(
                "SELECT 1 FROM snap_business_entry WHERE id = %s", (entry_id,)
            ).fetchone()
            is None
        ):
            raise HTTPException(404, "Business entry not found")
