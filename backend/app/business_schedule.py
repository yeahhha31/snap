from calendar import monthrange
from datetime import UTC, date, datetime, timedelta
from typing import Literal
from uuid import UUID, uuid4

import psycopg
from fastapi import APIRouter, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .business_expense_category import ExpenseClassification
from .business_reminder_dates import BusinessReminderDates, read_business_reminder_dates
from .ledger import PositiveMinor
from .snap_admin import Admin, audit

router = APIRouter(prefix="/api/v1/admin/business/scheduled", tags=["snap business"])

Cadence = Literal["weekly", "monthly", "quarterly", "yearly"]
Decision = Literal["record", "skip"]
_INPUT = (
    "id, currency, amount_minor, description, expense_category, custom_category, "
    "cadence, first_on, automatic, account_id"
)
_FIELDS = _INPUT + ", next_on, paused, archived"


class ScheduleSettings(ExpenseClassification):
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    amount_minor: PositiveMinor
    description: str = Field(min_length=1, max_length=160)
    automatic: bool = False
    account_id: UUID | None = None


class ExpenseSchedule(ScheduleSettings):
    id: UUID
    cadence: Cadence
    first_on: date = Field(ge=date(2020, 1, 1), le=date(2090, 12, 31))


class ScheduleView(ExpenseSchedule):
    next_on: date
    paused: bool
    archived: bool


class ListedSchedule(ScheduleView):
    account_name: str | None = None


class SchedulePage(BaseModel):
    items: list[ListedSchedule]
    has_more: bool
    business_reminders: BusinessReminderDates | None = None


class ScheduleState(BaseModel):
    model_config = ConfigDict(extra="forbid")

    paused: bool
    archived: bool = False


def validate_schedule_day(day: date) -> None:
    # UTC can differ from the owner's civil date by one day.
    if abs((day - datetime.now(UTC).date()).days) > 1:
        raise ValueError("Invalid current date")


class ScheduleDay(BaseModel):
    model_config = ConfigDict(extra="forbid")

    today: date

    @model_validator(mode="after")
    def reasonable_client_day(self):
        validate_schedule_day(self.today)
        return self


class OccurrenceDecision(ScheduleDay):
    due_on: date
    action: Decision


class Occurrence(BaseModel):
    due_on: date
    action: Decision
    entry_id: UUID | None


class ScheduledRun(BaseModel):
    recorded: int


def next_due(due: date, first: date, cadence: Cadence) -> date:
    if cadence == "weekly":
        return due + timedelta(days=7)
    months = {"monthly": 1, "quarterly": 3, "yearly": 12}[cadence]
    year, month = divmod(due.year * 12 + due.month - 1 + months, 12)
    return date(year, month + 1, min(first.day, monthrange(year, month + 1)[1]))


def schedule_view(row) -> ScheduleView:
    return ScheduleView(**dict(zip(_FIELDS.split(", "), row, strict=True)))


def validate_account(db, account_id: UUID | None, currency: str, admin: UUID) -> None:
    if account_id is None:
        return
    row = db.execute(
        "SELECT currency FROM snap_business_account WHERE id = %s AND created_by = %s",
        (account_id, admin),
    ).fetchone()
    if row is None:
        raise HTTPException(404, "Business account not found")
    if row[0] != currency:
        raise HTTPException(422, "Schedule currency must match the business account")


@router.get("", response_model_exclude_none=True)
def list_schedules(
    _admin: Admin, response: Response, offset: int = 0, reminders_on: date | None = None
) -> SchedulePage:
    response.headers["Cache-Control"] = "no-store"
    if not 0 <= offset <= 2**31 - 1:
        raise HTTPException(422, "Invalid offset")
    if reminders_on is not None:
        try:
            validate_schedule_day(reminders_on)
        except ValueError as error:
            raise HTTPException(422, str(error)) from error
    with psycopg.connect(connect_timeout=3) as db:
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
        rows = db.execute(
            f"""
            SELECT {_FIELDS},
                (SELECT a.name FROM snap_business_account a WHERE a.id = s.account_id)
            FROM snap_business_expense_schedule s
            ORDER BY archived, paused, next_on, id LIMIT 51 OFFSET %s
            """,
            (offset,),
        ).fetchall()
        reminders = (
            read_business_reminder_dates(db, reminders_on)
            if reminders_on is not None
            else None
        )
    return SchedulePage(
        items=[
            ListedSchedule(**schedule_view(row[:-1]).model_dump(), account_name=row[-1])
            for row in rows[:50]
        ],
        has_more=len(rows) > 50,
        business_reminders=reminders,
    )


@router.post("", status_code=201, response_model_exclude_none=True)
def create_schedule(schedule: ExpenseSchedule, admin: Admin) -> ScheduleView:
    fields = schedule.model_dump()
    values = tuple(fields[name] for name in _INPUT.split(", "))
    with psycopg.connect(connect_timeout=3) as db:
        validate_account(db, schedule.account_id, schedule.currency, admin)
        row = db.execute(
            f"""
            INSERT INTO snap_business_expense_schedule ({_INPUT}, next_on, account_owner_id)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING RETURNING {_FIELDS}
            """,
            (*values, schedule.first_on, admin if schedule.account_id else None),
        ).fetchone()
        if row is not None:
            audit(
                db,
                admin,
                "business.schedule.create",
                schedule.id,
                {"cadence": schedule.cadence},
            )
        else:
            row = db.execute(
                f"SELECT {_FIELDS} FROM snap_business_expense_schedule WHERE id = %s",
                (schedule.id,),
            ).fetchone()
            if row is None or row[: len(values)] != values:
                raise HTTPException(409, "Schedule identifier already used")
    return schedule_view(row)


@router.put("/{schedule_id}", response_model_exclude_none=True)
def edit_schedule(
    schedule_id: UUID, settings: ScheduleSettings, admin: Admin
) -> ScheduleView:
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            f"""
            SELECT {_FIELDS} FROM snap_business_expense_schedule
            WHERE id = %s AND NOT archived FOR UPDATE
            """,
            (schedule_id,),
        ).fetchone()
        if row is None:
            raise HTTPException(404, "Active schedule not found")
        previous = schedule_view(row)
        if "account_id" not in settings.model_fields_set:
            settings = settings.model_copy(update={"account_id": previous.account_id})
        validate_account(db, settings.account_id, settings.currency, admin)
        names = set(ScheduleSettings.model_fields)
        if previous.model_dump(include=names) == settings.model_dump():
            return previous
        updated = db.execute(
            f"""
            UPDATE snap_business_expense_schedule
            SET currency = %s, amount_minor = %s, description = %s, automatic = %s,
                expense_category = %s, custom_category = %s, account_id = %s, account_owner_id = %s
            WHERE id = %s RETURNING {_FIELDS}
            """,
            (
                settings.currency,
                settings.amount_minor,
                settings.description,
                settings.automatic,
                settings.expense_category,
                settings.custom_category,
                settings.account_id,
                admin if settings.account_id else None,
                schedule_id,
            ),
        ).fetchone()
        audit(db, admin, "business.schedule.edit", schedule_id, {})
        return schedule_view(updated)


@router.put("/{schedule_id}/state", status_code=204)
def change_schedule_state(
    schedule_id: UUID, change: ScheduleState, admin: Admin
) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        prior = db.execute(
            """
            SELECT paused, archived FROM snap_business_expense_schedule
            WHERE id = %s FOR UPDATE
            """,
            (schedule_id,),
        ).fetchone()
        if prior is None:
            raise HTTPException(404, "Schedule not found")
        if prior == (change.paused, change.archived):
            return
        db.execute(
            "UPDATE snap_business_expense_schedule SET paused = %s, archived = %s WHERE id = %s",
            (change.paused, change.archived, schedule_id),
        )
        audit(db, admin, "business.schedule.state", schedule_id, change.model_dump())


def apply_occurrence(
    db, schedule: ScheduleView, action: Decision, admin: UUID, booked_on: date
) -> Occurrence:
    due = schedule.next_on
    entry_id = None
    if action == "record":
        if schedule.account_id is not None:
            db.execute(
                "SELECT id FROM snap_business_account WHERE id = %s FOR UPDATE",
                (schedule.account_id,),
            ).fetchone()
        entry_id = uuid4()
        db.execute(
            """
            INSERT INTO snap_business_entry
                (id, kind, currency, amount_minor, booked_on, description,
                 expense_category, custom_category, created_by, account_id)
            VALUES (%s, 'expense', %s, %s, %s, %s, %s, %s, %s, %s)
            """,
            (
                entry_id,
                schedule.currency,
                schedule.amount_minor,
                booked_on,
                schedule.description,
                schedule.expense_category,
                schedule.custom_category,
                admin,
                schedule.account_id,
            ),
        )
    db.execute(
        """
        INSERT INTO snap_business_expense_occurrence (schedule_id, due_on, action, entry_id)
        VALUES (%s, %s, %s, %s)
        """,
        (schedule.id, due, action, entry_id),
    )
    db.execute(
        "UPDATE snap_business_expense_schedule SET next_on = %s WHERE id = %s",
        (next_due(due, schedule.first_on, schedule.cadence), schedule.id),
    )
    audit(
        db,
        admin,
        f"business.schedule.{action}",
        schedule.id,
        {"due_on": due.isoformat(), "entry_id": str(entry_id) if entry_id else None},
    )
    return Occurrence(due_on=due, action=action, entry_id=entry_id)


@router.post("/{schedule_id}/occurrence")
def decide_occurrence(
    schedule_id: UUID, decision: OccurrenceDecision, admin: Admin
) -> Occurrence:
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            f"SELECT {_FIELDS} FROM snap_business_expense_schedule WHERE id = %s FOR UPDATE",
            (schedule_id,),
        ).fetchone()
        if row is None:
            raise HTTPException(404, "Schedule not found")
        prior = db.execute(
            """
            SELECT action, entry_id FROM snap_business_expense_occurrence
            WHERE schedule_id = %s AND due_on = %s
            """,
            (schedule_id, decision.due_on),
        ).fetchone()
        if prior:
            if prior[0] != decision.action:
                raise HTTPException(409, "Occurrence already resolved")
            return Occurrence(
                due_on=decision.due_on, action=prior[0], entry_id=prior[1]
            )
        schedule = schedule_view(row)
        if (
            schedule.paused
            or schedule.archived
            or schedule.next_on != decision.due_on
            or decision.due_on > decision.today
        ):
            raise HTTPException(409, "Occurrence is not due")
        return apply_occurrence(db, schedule, decision.action, admin, decision.today)


def run_scheduled_expenses(db, today: date, admin: UUID) -> int:
    candidates = db.execute(
        """
        SELECT id, account_id FROM snap_business_expense_schedule
        WHERE automatic AND NOT paused AND NOT archived AND next_on <= %s
        ORDER BY next_on, id LIMIT 50 FOR UPDATE SKIP LOCKED
        """,
        (today,),
    ).fetchall()
    if not candidates:
        return 0
    schedule_ids = [row[0] for row in candidates]
    account_ids = sorted({row[1] for row in candidates if row[1] is not None})
    if account_ids:
        # Match the transfer lock order across every account in this batch.
        db.execute(
            "SELECT id FROM snap_business_account WHERE id = ANY(%s) ORDER BY id FOR UPDATE",
            (account_ids,),
        ).fetchall()
    recorded = 0
    # Keep a bounded batch so a long offline period cannot monopolize the API.
    for _ in range(50):
        row = db.execute(
            f"""
            SELECT {_FIELDS} FROM snap_business_expense_schedule
            WHERE id = ANY(%s) AND next_on <= %s
            ORDER BY next_on, id LIMIT 1
            """,
            (schedule_ids, today),
        ).fetchone()
        if row is None:
            break
        schedule = schedule_view(row)
        apply_occurrence(db, schedule, "record", admin, schedule.next_on)
        recorded += 1
    return recorded


@router.post("/run")
def record_automatic_expenses(day: ScheduleDay, admin: Admin) -> ScheduledRun:
    with psycopg.connect(connect_timeout=3) as db:
        return ScheduledRun(recorded=run_scheduled_expenses(db, day.today, admin))
