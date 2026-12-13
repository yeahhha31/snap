from datetime import date
from typing import Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .business_expense_category import ExpenseCategory, ExpenseClassification
from .business_reminder_dates import BusinessReminderDates, read_business_reminder_dates
from .business_schedule import run_scheduled_expenses, validate_schedule_day
from .business_tax import estimate_tax, lock_tax, paid_amount
from .ledger import PositiveMinor
from .snap_admin import Admin, audit

router = APIRouter(prefix="/api/v1/admin/business", tags=["snap business"])

EntryKind = Literal["revenue", "expense", "tax"]
ReportCategory = ExpenseCategory | Literal["tax", "uncategorized"]
_FIELDS = (
    "id, kind, currency, amount_minor, booked_on, description, "
    "expense_category, custom_category, account_id"
)
_PAGE_SIZE = 50


class BusinessEntry(ExpenseClassification):
    id: UUID
    kind: EntryKind
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    amount_minor: PositiveMinor
    booked_on: date
    description: str = Field(min_length=1, max_length=160)
    account_id: UUID | None = None

    @model_validator(mode="after")
    def category_on_expense(self):
        if self.expense_category is not None and self.kind != "expense":
            raise ValueError("Only expenses have an editable category")
        return self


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


class BusinessReportWindow(BusinessWindow):
    expense_category: ReportCategory | None = None
    run_schedule_on: date | None = None
    expense_currency: str | None = Field(default=None, pattern=r"^[A-Z]{3}$")
    custom_category: str | None = Field(default=None, min_length=1, max_length=60)

    @model_validator(mode="after")
    def valid_filter(self):
        if self.custom_category is not None and self.expense_category != "custom":
            raise ValueError("A custom label belongs to a custom category")
        if self.expense_currency is not None and self.expense_category is None:
            raise ValueError("An expense currency filter requires a category")
        if self.run_schedule_on is not None:
            validate_schedule_day(self.run_schedule_on)
        return self


class ExpenseTotals(BaseModel):
    currency: str
    category: ReportCategory
    custom_category: str | None
    amount_minor: str
    count: int


class CurrencyTotals(BaseModel):
    currency: str
    revenue: str
    expenses: str
    taxes: str
    profit: str


class PayoutTotals(BaseModel):
    currency: str
    outstanding_minor: str
    received_minor: str


def read_payout_totals(db, since: date, through: date) -> list[PayoutTotals]:
    rows = db.execute(
        """
        SELECT p.currency,
               COALESCE(sum(p.gross_minor - p.fee_minor - p.withholding_minor
                   - COALESCE(r.amount, 0)) FILTER (WHERE p.state <> 'cancelled'), 0),
               COALESCE(sum(r.in_period), 0)
        FROM snap_business_payout p
        LEFT JOIN LATERAL (
            SELECT sum(amount_minor) AS amount,
                   sum(amount_minor) FILTER (WHERE received_on BETWEEN %s AND %s) AS in_period
            FROM snap_business_payout_receipt WHERE payout_id = p.id
        ) r ON true
        GROUP BY p.currency ORDER BY p.currency
        """,
        (since, through),
    ).fetchall()
    return [
        PayoutTotals(
            currency=currency, outstanding_minor=str(due), received_minor=str(received)
        )
        for currency, due, received in rows
    ]


class BusinessOverviewEntry(BusinessEntry):
    account_name: str | None = None
    transfer_fee_id: UUID | None = None


class FxTotals(BaseModel):
    currency: str
    gain_minor: str
    loss_minor: str
    net_minor: str
    unvalued: int


class BusinessOverview(BaseModel):
    items: list[BusinessOverviewEntry]
    totals: list[CurrencyTotals]
    has_more: bool
    payouts: list[PayoutTotals]
    fx_differences: list[FxTotals] | None = None
    expense_categories: list[ExpenseTotals]
    scheduled_due: int | None = None
    business_reminders: BusinessReminderDates | None = None


def entry_row(row) -> BusinessEntry:
    return BusinessEntry(**dict(zip(_FIELDS.split(", "), row, strict=True)))


@router.post("/overview", response_model_exclude_none=True)
def business_overview(
    window: BusinessReportWindow, admin: Admin, response: Response
) -> BusinessOverview:
    response.headers["Cache-Control"] = "no-store"
    if window.run_schedule_on is not None:
        with psycopg.connect(connect_timeout=3) as db:
            run_scheduled_expenses(db, window.run_schedule_on, admin)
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
        categories = db.execute(
            """
            SELECT currency, CASE WHEN kind = 'tax' THEN 'tax'
                          ELSE COALESCE(expense_category, 'uncategorized') END AS category,
                   custom_category, sum(amount_minor), count(*)
            FROM snap_business_entry
            WHERE voided_at IS NULL AND booked_on BETWEEN %s AND %s
              AND kind IN ('expense', 'tax')
            GROUP BY currency, category, custom_category
            ORDER BY currency, sum(amount_minor) DESC, category, custom_category
            """,
            (window.since, window.through),
        ).fetchall()
        category = window.expense_category
        entry_filter = ""
        params = ()
        if category == "tax":
            entry_filter = "AND kind = 'tax'"
        elif category == "uncategorized":
            entry_filter = "AND kind = 'expense' AND expense_category IS NULL"
        elif category is not None:
            entry_filter = "AND kind = 'expense' AND expense_category = %s"
            params = (category,)
            if window.custom_category is not None:
                entry_filter += " AND custom_category = %s"
                params += (window.custom_category,)
        if window.expense_currency is not None:
            entry_filter += " AND currency = %s"
            params += (window.expense_currency,)
        entries = db.execute(
            f"""
            SELECT {_FIELDS},
                (SELECT a.name FROM snap_business_account a WHERE a.id = e.account_id),
                e.transfer_fee_id
            FROM snap_business_entry e
            WHERE voided_at IS NULL AND booked_on BETWEEN %s AND %s {entry_filter}
            ORDER BY booked_on DESC, created_at DESC, id DESC
            LIMIT %s OFFSET %s
            """,
            (window.since, window.through, *params, _PAGE_SIZE + 1, window.offset),
        ).fetchall()
        payouts = read_payout_totals(db, window.since, window.through)
        fx = db.execute(
            """
            SELECT destination.currency,
                   COALESCE(sum(t.received_minor - t.carrying_minor)
                       FILTER (WHERE t.received_minor > t.carrying_minor), 0),
                   COALESCE(sum(t.carrying_minor - t.received_minor)
                       FILTER (WHERE t.received_minor < t.carrying_minor), 0),
                   count(*) FILTER (WHERE t.carrying_minor IS NULL)
            FROM snap_business_transfer t
            JOIN snap_business_account source ON source.id = t.source_id
            JOIN snap_business_account destination ON destination.id = t.destination_id
            WHERE t.created_by = %s AND source.currency <> destination.currency
              AND t.created_at >= (%s::date::timestamp AT TIME ZONE 'UTC')
              AND t.created_at < ((%s::date + 1)::timestamp AT TIME ZONE 'UTC')
            GROUP BY destination.currency ORDER BY destination.currency
            """,
            (admin, window.since, window.through),
        ).fetchall()

        pending = (
            db.execute(
                """
                SELECT count(*) FROM snap_business_expense_schedule
                WHERE NOT paused AND NOT archived AND next_on <= %s
                """,
                (window.run_schedule_on,),
            ).fetchone()[0]
            if window.run_schedule_on is not None
            else None
        )
        reminders = (
            read_business_reminder_dates(db, window.run_schedule_on)
            if window.run_schedule_on is not None
            else None
        )

    return BusinessOverview(
        items=[
            BusinessOverviewEntry(
                **entry_row(row[:-2]).model_dump(),
                account_name=row[-2],
                transfer_fee_id=row[-1],
            )
            for row in entries[:_PAGE_SIZE]
        ],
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
        payouts=payouts,
        fx_differences=[
            FxTotals(
                currency=currency,
                gain_minor=str(gain),
                loss_minor=str(loss),
                net_minor=str(gain - loss),
                unvalued=unvalued,
            )
            for currency, gain, loss, unvalued in fx
        ]
        or None,
        scheduled_due=pending,
        business_reminders=reminders,
        expense_categories=[
            ExpenseTotals(
                currency=currency,
                category=category,
                custom_category=custom,
                amount_minor=str(amount),
                count=count,
            )
            for currency, category, custom, amount, count in categories
        ],
    )


@router.post("/entries", status_code=201, response_model_exclude_none=True)
def record_business_entry(
    entry: BusinessEntry, admin: Admin, response: Response
) -> BusinessEntry:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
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
            if account[0] != entry.currency:
                raise HTTPException(
                    422, "Entry currency must match the business account"
                )
        row = db.execute(
            f"""
            INSERT INTO snap_business_entry
                ({_FIELDS}, created_by)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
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
                entry.expense_category,
                entry.custom_category,
                entry.account_id,
                admin,
            ),
        ).fetchone()
        if row is not None:
            detail = {"kind": entry.kind}
            if entry.account_id is not None:
                detail["account_id"] = str(entry.account_id)
            audit(db, admin, "business.record", entry.id, detail)
            return entry_row(row)
        previous = db.execute(
            f"SELECT {_FIELDS}, voided_at FROM snap_business_entry WHERE id = %s",
            (entry.id,),
        ).fetchone()
        if previous is None or previous[-1] is not None:
            raise HTTPException(409, "Business entry identifier already used")
        existing = entry_row(previous[:-1])
        editable = {"expense_category", "custom_category"}
        if existing.model_dump(exclude=editable) != entry.model_dump(exclude=editable):
            raise HTTPException(409, "Business entry identifier already used")
        return existing


@router.put("/entries/{entry_id}/category", response_model_exclude_none=True)
def categorize_business_expense(
    entry_id: UUID, change: ExpenseClassification, admin: Admin, response: Response
) -> BusinessEntry:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            f"""
            SELECT {_FIELDS} FROM snap_business_entry
            WHERE id = %s AND kind = 'expense' AND voided_at IS NULL FOR UPDATE
            """,
            (entry_id,),
        ).fetchone()
        if row is None:
            raise HTTPException(404, "Active business expense not found")
        old = entry_row(row)
        if (old.expense_category, old.custom_category) == (
            change.expense_category,
            change.custom_category,
        ):
            return old
        updated = db.execute(
            f"""
            UPDATE snap_business_entry SET expense_category = %s, custom_category = %s
            WHERE id = %s RETURNING {_FIELDS}
            """,
            (change.expense_category, change.custom_category, entry_id),
        ).fetchone()
        audit(
            db,
            admin,
            "business.expense.category",
            entry_id,
            {"from": old.expense_category, "to": change.expense_category},
        )
        return entry_row(updated)


@router.delete("/entries/{entry_id}", status_code=204)
def void_business_entry(entry_id: UUID, admin: Admin) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        entry = db.execute(
            """
            SELECT e.account_id, e.voided_at, p.tax_id, p.consumed_minor
            FROM snap_business_entry e LEFT JOIN snap_business_tax_payment p ON p.entry_id = e.id
            WHERE e.id = %s
            """,
            (entry_id,),
        ).fetchone()
        if entry is None:
            raise HTTPException(404, "Business entry not found")
        account_id, voided_at, tax_id, consumed = entry
        if voided_at is not None:
            return
        tax = lock_tax(db, tax_id, admin) if tax_id is not None else None
        if account_id is not None:
            # Account assignment is immutable; use the same lock as transfers.
            db.execute(
                "SELECT id FROM snap_business_account WHERE id = %s FOR UPDATE",
                (account_id,),
            ).fetchone()
        updated = db.execute(
            """
            UPDATE snap_business_entry SET voided_at = now()
            WHERE id = %s AND voided_at IS NULL RETURNING kind
            """,
            (entry_id,),
        ).fetchone()
        if updated is not None:
            if tax is not None and consumed:
                plan, reserved = tax
                unpaid = max(
                    0,
                    estimate_tax(plan.base_minor, plan.rate_bp)
                    - paid_amount(db, plan.id),
                )
                db.execute(
                    "UPDATE snap_business_tax SET reserved_minor = %s WHERE id = %s",
                    (min(reserved + consumed, unpaid), plan.id),
                )
            audit(db, admin, "business.void", entry_id, {"kind": updated[0]})
