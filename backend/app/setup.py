from typing import Annotated, Literal

import psycopg
from fastapi import APIRouter, Depends, Response
from psycopg.types.json import Jsonb
from pydantic import BaseModel, ConfigDict, Field

from .auth import Account, current_account

router = APIRouter(prefix="/api/v1/setup", tags=["setup"])
Currency = Annotated[str, Field(pattern=r"^[A-Z]{3}$")]
Amount = Annotated[str, Field(pattern=r"^[0-9]{1,14}(\.[0-9]{1,6})?$")]
IncomeKind = Literal["salary", "freelance", "business", "multiple", "irregular", "none"]
Interest = Literal["expenses", "savings", "debts", "emergency", "purchase", "planning"]


class SetupDraft(BaseModel):
    model_config = ConfigDict(extra="forbid")

    step: int = Field(default=1, ge=1, le=7)
    completed: bool = False
    name: str | None = Field(default=None, max_length=100)
    country: str | None = Field(default=None, pattern=r"^[A-Z]{2}$")
    income_currency: Currency | None = None
    expense_currency: Currency | None = None
    reporting_currency: Currency | None = None
    additional_currency: Currency | None = None
    income_kind: IncomeKind | None = None
    net_income: Amount | None = None
    frequency: Literal["weekly", "monthly", "irregular"] | None = None
    payday: int | None = Field(default=None, ge=1, le=31)
    advance_day: int | None = Field(default=None, ge=1, le=31)
    advance_amount: Amount | None = None
    additional_income: str | None = Field(default=None, max_length=200)
    cash_balance: Amount | None = None
    card_balance: Amount | None = None
    bank_balance: Amount | None = None
    interests: list[Interest] = Field(default_factory=list, max_length=6)


@router.get("")
async def get_setup(
    response: Response, account: Annotated[Account, Depends(current_account)]
) -> SetupDraft:
    response.headers["Cache-Control"] = "no-store"
    async with await psycopg.AsyncConnection.connect(connect_timeout=3) as db:
        cursor = await db.execute(
            "SELECT draft FROM snap_setup WHERE user_id = %s", (account.id,)
        )
        row = await cursor.fetchone()
    return SetupDraft.model_validate(row[0]) if row else SetupDraft()


@router.put("")
async def save_setup(
    draft: SetupDraft,
    response: Response,
    account: Annotated[Account, Depends(current_account)],
) -> SetupDraft:
    response.headers["Cache-Control"] = "no-store"
    async with await psycopg.AsyncConnection.connect(connect_timeout=3) as db:
        await db.execute(
            """
            INSERT INTO snap_setup (user_id, draft) VALUES (%s, %s)
            ON CONFLICT (user_id) DO UPDATE SET draft = EXCLUDED.draft, updated_at = now()
            """,
            (account.id, Jsonb(draft.model_dump())),
        )
    return draft
