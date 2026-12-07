from datetime import UTC
from typing import Annotated, Literal
from uuid import UUID

import psycopg
from fastapi import APIRouter, Depends, HTTPException, Query
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, model_validator

from .auth import Account, current_account

router = APIRouter(prefix="/api/v1", tags=["ledger"])
Owner = Annotated[Account, Depends(current_account)]
Minor = Annotated[int, Field(strict=True, ge=-(10**15), le=10**15)]
PositiveMinor = Annotated[int, Field(strict=True, gt=0, le=10**15)]


class AccountSettings(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    name: str = Field(min_length=1, max_length=100)
    account_type: Literal["cash", "card", "bank", "saving", "wallet", "custom"] = (
        "custom"
    )
    archived: bool = False
    include_in_balance: bool = True
    include_in_budget: bool = True


class AccountInput(AccountSettings):
    id: UUID
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    opening_minor: Minor = 0


class AccountBalance(AccountInput):
    balance_minor: int


class AccountPage(BaseModel):
    items: list[AccountBalance]


class OperationInput(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    client_id: UUID
    kind: Literal["income", "expense", "transfer", "exchange"]
    account_id: UUID
    amount_minor: PositiveMinor
    destination_id: UUID | None = None
    destination_amount_minor: PositiveMinor | None = None
    occurred_at: AwareDatetime
    category: str | None = Field(default=None, min_length=1, max_length=100)
    memo: str | None = Field(default=None, max_length=400)

    @model_validator(mode="after")
    def check_postings(self):
        if self.kind in ("transfer", "exchange"):
            if self.destination_id is None or self.destination_id == self.account_id:
                raise ValueError("Choose a different destination account")
            if self.kind == "exchange" and self.destination_amount_minor is None:
                raise ValueError(
                    "Enter the amount received in the destination currency"
                )
            if self.kind == "transfer" and self.destination_amount_minor is not None:
                raise ValueError("Same-currency transfers have one amount")
        elif (
            self.destination_id is not None or self.destination_amount_minor is not None
        ):
            raise ValueError("Income and expenses have one account")
        return self


class Operation(OperationInput):
    id: int


class OperationPage(BaseModel):
    items: list[Operation]
    next_before: int | None


@router.get("/accounts")
def list_accounts(owner: Owner) -> AccountPage:
    with psycopg.connect(connect_timeout=3) as db:
        rows = db.execute(
            """
            SELECT a.id, a.name, a.currency, a.opening_minor,
                   a.opening_minor + COALESCE(SUM(p.amount_minor), 0),
                   a.account_type, a.archived, a.include_in_balance, a.include_in_budget
            FROM financial_account a LEFT JOIN financial_posting p
                 ON p.user_id = a.user_id AND p.account_id = a.id
            WHERE a.user_id = %s GROUP BY a.user_id, a.id ORDER BY a.name, a.id
            """,
            (owner.id,),
        ).fetchall()
    return AccountPage(
        items=[
            AccountBalance(
                id=row[0],
                name=row[1],
                currency=row[2],
                opening_minor=row[3],
                balance_minor=int(row[4]),
                account_type=row[5],
                archived=row[6],
                include_in_balance=row[7],
                include_in_budget=row[8],
            )
            for row in rows
        ]
    )


@router.post("/accounts", status_code=201)
def create_account(payload: AccountInput, owner: Owner) -> AccountInput:
    record = payload.model_dump(mode="json")
    with psycopg.connect(connect_timeout=3) as db:
        created = db.execute(
            """
            INSERT INTO financial_account
                (user_id, id, name, currency, opening_minor, account_type, archived,
                 include_in_balance, include_in_budget, creation_payload)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            ON CONFLICT (user_id, id) DO NOTHING RETURNING id
            """,
            (
                owner.id,
                payload.id,
                payload.name,
                payload.currency,
                payload.opening_minor,
                payload.account_type,
                payload.archived,
                payload.include_in_balance,
                payload.include_in_budget,
                Jsonb(record),
            ),
        ).fetchone()
        if created is None:
            existing = db.execute(
                """
                SELECT creation_payload FROM financial_account
                WHERE user_id = %s AND id = %s
                """,
                (owner.id, payload.id),
            ).fetchone()
            if existing is None or existing[0] != record:
                raise HTTPException(409, "Account identifier already used")
    return payload


@router.put("/accounts/{account_id}/settings")
def update_account(
    account_id: UUID, payload: AccountSettings, owner: Owner
) -> AccountSettings:
    with psycopg.connect(connect_timeout=3) as db:
        updated = db.execute(
            """
            UPDATE financial_account SET name = %s, account_type = %s,
                archived = %s, include_in_balance = %s, include_in_budget = %s
            WHERE user_id = %s AND id = %s RETURNING id
            """,
            (
                payload.name,
                payload.account_type,
                payload.archived,
                payload.include_in_balance,
                payload.include_in_budget,
                owner.id,
                account_id,
            ),
        ).fetchone()
        if updated is None:
            raise HTTPException(404, "Account not found")
    return payload


@router.post("/operations", status_code=201)
def create_operation(payload: OperationInput, owner: Owner) -> Operation:
    record = payload.model_dump(mode="json")
    record["occurred_at"] = payload.occurred_at.astimezone(UTC).isoformat()
    with psycopg.connect(connect_timeout=3) as db:
        created = db.execute(
            """
            INSERT INTO financial_operation (user_id, client_id, payload) VALUES (%s, %s, %s)
            ON CONFLICT (user_id, client_id) DO NOTHING RETURNING id
            """,
            (owner.id, payload.client_id, Jsonb(record)),
        ).fetchone()
        if created is None:
            existing = db.execute(
                "SELECT id, payload FROM financial_operation WHERE user_id = %s AND client_id = %s",
                (owner.id, payload.client_id),
            ).fetchone()
            if existing[1] != record:
                raise HTTPException(409, "Operation identifier already used")
            return Operation(id=existing[0], **record)

        accounts = [payload.account_id]
        if payload.destination_id:
            accounts.append(payload.destination_id)

        rows = db.execute(
            """
            SELECT id, currency, archived FROM financial_account
            WHERE user_id = %s AND id = ANY(%s) ORDER BY id FOR SHARE
            """,
            (owner.id, accounts),
        ).fetchall()
        if len(rows) != len(accounts):
            raise HTTPException(404, "Account not found")
        if any(archived for _, _, archived in rows):
            raise HTTPException(409, "Archived account")
        currencies = {account_id: currency for account_id, currency, _ in rows}

        postings = [
            (
                payload.account_id,
                payload.amount_minor
                if payload.kind == "income"
                else -payload.amount_minor,
            )
        ]
        if payload.destination_id:
            same = currencies[payload.account_id] == currencies[payload.destination_id]
            if same != (payload.kind == "transfer"):
                raise HTTPException(
                    422, "Operation does not match the account currencies"
                )
            postings.append(
                (
                    payload.destination_id,
                    payload.destination_amount_minor or payload.amount_minor,
                )
            )
        db.cursor().executemany(
            "INSERT INTO financial_posting VALUES (%s, %s, %s, %s)",
            [(owner.id, created[0], account, amount) for account, amount in postings],
        )
    return Operation(id=created[0], **record)


@router.get("/operations")
def list_operations(
    owner: Owner,
    before: Annotated[int, Query(gt=0)] = 2**63 - 1,
    limit: Annotated[int, Query(ge=1, le=100)] = 30,
) -> OperationPage:
    with psycopg.connect(connect_timeout=3) as db:
        rows = db.execute(
            """
            SELECT id, payload FROM financial_operation WHERE user_id = %s AND id < %s
            ORDER BY id DESC LIMIT %s
            """,
            (owner.id, before, limit + 1),
        ).fetchall()
    items = [Operation(id=row[0], **row[1]) for row in rows[:limit]]
    return OperationPage(
        items=items, next_before=items[-1].id if len(rows) > limit else None
    )
