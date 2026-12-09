from datetime import datetime
from typing import Annotated, Literal

import psycopg
from fastapi import APIRouter, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from .ledger import Owner as SignedIn

router = APIRouter(prefix="/api/v1", tags=["entitlements"])
Source = Literal[
    "app_store", "google_play", "web", "trial", "gift", "promo", "referral"
]
Placement = Literal["home", "history", "analytics", "goals", "debts", "payments"]


class AdPolicy(BaseModel):
    model_config = ConfigDict(extra="forbid")

    enabled: bool
    native: bool
    interstitial: bool
    rewarded: bool
    history_every: Annotated[int, Field(strict=True, ge=10, le=100)]
    minimum_interval_minutes: Annotated[int, Field(strict=True, ge=5, le=120)]
    placements: set[Placement]
    platforms: set[Literal["ios", "android"]] = Field(default_factory=set)
    countries: set[Annotated[str, Field(pattern=r"^[A-Z]{2}$")]] = Field(
        default_factory=set, max_length=249
    )
    min_build: Annotated[int, Field(strict=True, ge=1, le=2**31 - 1)] | None = None
    max_build: Annotated[int, Field(strict=True, ge=1, le=2**31 - 1)] | None = None

    @model_validator(mode="after")
    def check_build_range(self):
        if self.min_build is not None and self.max_build is not None:
            if self.min_build > self.max_build:
                raise ValueError("Invalid app build interval")
        return self


class VersionedAdPolicy(AdPolicy):
    revision: Annotated[int, Field(strict=True, ge=0)]


class Membership(BaseModel):
    tier: Literal["free", "plus"]
    owner: bool
    expires_at: datetime | None
    sources: list[Source]
    ads: AdPolicy


def read_ad_policy(db: psycopg.Connection) -> VersionedAdPolicy:
    revision, settings = db.execute(
        "SELECT revision, settings FROM snap_ad_policy WHERE singleton"
    ).fetchone()
    return VersionedAdPolicy(revision=revision, **settings)


def access_summary(db: psycopg.Connection, user_id) -> Membership:
    owner = (
        db.execute("SELECT 1 FROM snap_owner WHERE user_id = %s", (user_id,)).fetchone()
        is not None
    )
    active = db.execute(
        """
        SELECT source, ends_at FROM plus_entitlement
        WHERE user_id = %s AND revoked_at IS NULL AND starts_at <= now()
          AND (ends_at IS NULL OR ends_at > now())
        """,
        (user_id,),
    ).fetchall()
    plus = owner or bool(active)
    perpetual = owner or any(end is None for _, end in active)
    expires = None if perpetual or not active else max(end for _, end in active)
    ads = AdPolicy.model_validate(read_ad_policy(db).model_dump(exclude={"revision"}))
    if plus:
        ads = ads.model_copy(
            update={
                "enabled": False,
                "native": False,
                "interstitial": False,
                "rewarded": False,
                "placements": set(),
            }
        )
    return Membership(
        tier="plus" if plus else "free",
        owner=owner,
        expires_at=expires,
        sources=sorted({source for source, _ in active}),
        ads=ads,
    )


@router.get("/membership")
def membership(account: SignedIn, response: Response) -> Membership:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        return access_summary(db, account.id)
