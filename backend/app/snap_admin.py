import hmac
import time
from datetime import datetime
from typing import Annotated
from uuid import UUID

import psycopg
from fastapi import APIRouter, Depends, Header, HTTPException, Request, Response
from fastapi.security import HTTPAuthorizationCredentials
from psycopg.types.json import Jsonb
from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, model_validator

from .auth import EmailPayload, bearer, limit
from .auth_security import create_token, token_digest
from .ledger import Owner as SignedIn
from .monetization import VersionedAdPolicy, read_ad_policy
from .owner import configured_secret, totp_code

router = APIRouter(prefix="/api/v1/admin", tags=["snap admin"])
AuthHeader = Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)]
Reason = Annotated[str, Field(min_length=1, max_length=400)]


class StepUpRequest(BaseModel):
    code: str = Field(pattern=r"^[0-9]{6}$")


class StepUp(BaseModel):
    token: str
    expires_at: datetime


class GiftRequest(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    id: UUID
    user_id: UUID
    starts_at: AwareDatetime
    ends_at: AwareDatetime | None
    reason: Reason


class GiftChange(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)

    ends_at: AwareDatetime | None
    reason: Reason


class Gift(BaseModel):
    id: UUID
    user_id: UUID
    starts_at: datetime
    ends_at: datetime | None
    reason: str
    revoked_at: datetime | None


class Subject(BaseModel):
    id: UUID
    email: str
    gifts: list[Gift]


GIFT_FIELDS = "id, user_id, starts_at, ends_at, reason, revoked_at"


def audit(db, actor, action, target, detail):
    db.execute(
        "INSERT INTO admin_audit(actor_id, action, target_id, detail) VALUES (%s, %s, %s, %s)",
        (actor, action, target, Jsonb(detail)),
    )


def gift_row(row) -> Gift:
    return Gift(**dict(zip(Gift.model_fields, row, strict=True)))


@router.post("/confirm")
def step_up(
    payload: StepUpRequest,
    account: SignedIn,
    credentials: AuthHeader,
    request: Request,
    response: Response,
) -> StepUp:
    response.headers["Cache-Control"] = "no-store"
    secret = configured_secret()
    if credentials is None or secret is None:
        raise HTTPException(403, "Owner confirmation unavailable")
    limit(request, "admin-confirm", str(account.id), 5)
    step = int(time.time()) // 30
    matched = next(
        (
            counter
            for counter in (step, step - 1)
            if hmac.compare_digest(totp_code(secret, counter), payload.code)
        ),
        None,
    )
    if matched is None:
        raise HTTPException(403, "Owner confirmation failed")
    token = create_token()
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            """
            UPDATE snap_owner SET last_totp_step = %s
            WHERE user_id = %s AND last_totp_step < %s
            RETURNING user_id
            """,
            (matched, account.id, matched),
        ).fetchone()
        if row is None:
            raise HTTPException(403, "Owner confirmation failed")
        db.execute(
            "DELETE FROM admin_step_up WHERE user_id = %s AND expires_at <= now()",
            (account.id,),
        )
        expires = db.execute(
            """
            INSERT INTO admin_step_up (token_digest, access_digest, user_id, expires_at)
            SELECT %s, access_digest, user_id, LEAST(now() + interval '5 minutes', absolute_expires_at)
            FROM auth_session WHERE access_digest = %s AND user_id = %s AND access_expires_at > now()
            RETURNING expires_at
            """,
            (token_digest(token), token_digest(credentials.credentials), account.id),
        ).fetchone()
        if expires is None:
            raise HTTPException(401, "Session expired")
        audit(db, account.id, "owner.confirm", None, {})
    return StepUp(token=token, expires_at=expires[0])


def owner_only(
    account: SignedIn,
    credentials: AuthHeader,
    admin_token: Annotated[
        str | None, Header(alias="X-Snap-Admin-Token", max_length=128)
    ] = None,
) -> UUID:
    if credentials is None or not admin_token or configured_secret() is None:
        raise HTTPException(403, "Owner confirmation required")
    with psycopg.connect(connect_timeout=3) as db:
        allowed = db.execute(
            """
            SELECT 1 FROM admin_step_up a JOIN snap_owner o ON o.user_id = a.user_id
            WHERE a.token_digest = %s AND a.access_digest = %s AND a.user_id = %s
              AND a.expires_at > now()
            """,
            (
                token_digest(admin_token),
                token_digest(credentials.credentials),
                account.id,
            ),
        ).fetchone()
    if allowed is None:
        raise HTTPException(403, "Owner confirmation required")
    return account.id


Admin = Annotated[UUID, Depends(owner_only)]


class AdminWindow(BaseModel):
    model_config = ConfigDict(extra="forbid")

    since: AwareDatetime
    until: AwareDatetime

    @model_validator(mode="after")
    def ordered(self):
        if self.until <= self.since:
            raise ValueError("Invalid reporting period")
        return self


class AdminOverview(BaseModel):
    users: int
    registrations: int
    plus: int
    free: int
    gifts: int
    trials: int


@router.post("/overview")
def overview(window: AdminWindow, _admin: Admin, response: Response) -> AdminOverview:
    response.headers["Cache-Control"] = "no-store"
    with psycopg.connect(connect_timeout=3) as db:
        users, registrations, plus, gifts, trials = db.execute(
            """
            WITH active AS (
                SELECT user_id, bool_or(source = 'gift') AS gift,
                       bool_or(source = 'trial') AS trial
                FROM plus_entitlement
                WHERE revoked_at IS NULL AND starts_at <= now()
                  AND (ends_at IS NULL OR ends_at > now())
                GROUP BY user_id
            )
            SELECT count(*),
                   count(*) FILTER (WHERE u.created_at >= %s AND u.created_at < %s),
                   count(*) FILTER (WHERE a.user_id IS NOT NULL OR o.user_id IS NOT NULL),
                   count(*) FILTER (WHERE a.gift),
                   count(*) FILTER (WHERE a.trial)
            FROM snap_user u
            LEFT JOIN active a ON a.user_id = u.id
            LEFT JOIN snap_owner o ON o.user_id = u.id
            """,
            (window.since, window.until),
        ).fetchone()
    return AdminOverview(
        users=users,
        registrations=registrations,
        plus=plus,
        free=users - plus,
        gifts=gifts,
        trials=trials,
    )


@router.post("/find-user")
def find_user(payload: EmailPayload, _admin: Admin) -> Subject:
    with psycopg.connect(connect_timeout=3) as db:
        user = db.execute(
            "SELECT id, email FROM snap_user WHERE email = %s", (payload.email,)
        ).fetchone()
        if user is None:
            raise HTTPException(404, "User not found")
        rows = db.execute(
            f"""
            SELECT {GIFT_FIELDS} FROM plus_entitlement
            WHERE user_id = %s AND source = 'gift'
            ORDER BY starts_at DESC, id LIMIT 100
            """,
            (user[0],),
        ).fetchall()
    return Subject(id=user[0], email=user[1], gifts=[gift_row(row) for row in rows])


@router.post("/gifts", status_code=201)
def grant_gift(payload: GiftRequest, admin: Admin) -> Gift:
    if payload.ends_at is not None and payload.ends_at <= payload.starts_at:
        raise HTTPException(422, "Expiry must follow the start of the gift")
    with psycopg.connect(connect_timeout=3) as db:
        user = db.execute(
            "SELECT id FROM snap_user WHERE id = %s FOR KEY SHARE", (payload.user_id,)
        ).fetchone()
        if user is None:
            raise HTTPException(404, "User not found")
        created = db.execute(
            f"""
            INSERT INTO plus_entitlement (id, user_id, source, starts_at, ends_at, reason, granted_by)
            VALUES (%s, %s, 'gift', %s, %s, %s, %s)
            ON CONFLICT (id) DO NOTHING
            RETURNING {GIFT_FIELDS}
            """,
            (
                payload.id,
                payload.user_id,
                payload.starts_at,
                payload.ends_at,
                payload.reason,
                admin,
            ),
        ).fetchone()
        if created is not None:
            audit(
                db,
                admin,
                "plus.gift",
                payload.user_id,
                {"id": str(payload.id), "reason": payload.reason},
            )
            return gift_row(created)
        previous = db.execute(
            f"SELECT {GIFT_FIELDS} FROM plus_entitlement WHERE id = %s AND source = 'gift'",
            (payload.id,),
        ).fetchone()
        expected = (
            payload.id,
            payload.user_id,
            payload.starts_at,
            payload.ends_at,
            payload.reason,
        )
        if previous is None or previous[:5] != expected:
            raise HTTPException(409, "Gift identifier already used")
        return gift_row(previous)


@router.put("/gifts/{gift_id}")
def change_gift(gift_id: UUID, payload: GiftChange, admin: Admin) -> Gift:
    with psycopg.connect(connect_timeout=3) as db:
        previous = db.execute(
            f"""
            SELECT {GIFT_FIELDS} FROM plus_entitlement
            WHERE id = %s AND source = 'gift' AND revoked_at IS NULL FOR UPDATE
            """,
            (gift_id,),
        ).fetchone()
        if previous is None:
            raise HTTPException(404, "Active gift not found")
        if payload.ends_at is not None and payload.ends_at <= previous[2]:
            raise HTTPException(422, "Expiry must follow the start of the gift")
        if payload.ends_at == previous[3]:
            return gift_row(previous)
        changed = db.execute(
            f"""
            UPDATE plus_entitlement SET ends_at = %s
            WHERE id = %s RETURNING {GIFT_FIELDS}
            """,
            (payload.ends_at, gift_id),
        ).fetchone()
        audit(
            db,
            admin,
            "plus.change",
            previous[1],
            {
                "id": str(gift_id),
                "reason": payload.reason,
                "previous_expiry": previous[3].isoformat() if previous[3] else None,
                "new_expiry": payload.ends_at.isoformat() if payload.ends_at else None,
            },
        )
        return gift_row(changed)


@router.delete("/gifts/{gift_id}", status_code=204)
def revoke_gift(gift_id: UUID, admin: Admin) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        changed = db.execute(
            """
            UPDATE plus_entitlement SET revoked_at = now()
            WHERE id = %s AND source = 'gift' AND revoked_at IS NULL
            RETURNING user_id
            """,
            (gift_id,),
        ).fetchone()
        if changed:
            audit(db, admin, "plus.revoke", changed[0], {"id": str(gift_id)})
        elif (
            db.execute(
                "SELECT 1 FROM plus_entitlement WHERE id = %s AND source = 'gift'",
                (gift_id,),
            ).fetchone()
            is None
        ):
            raise HTTPException(404, "Gift not found")


@router.get("/ads")
def ads(_admin: Admin) -> VersionedAdPolicy:
    with psycopg.connect(connect_timeout=3) as db:
        return read_ad_policy(db)


@router.put("/ads")
def update_ads(payload: VersionedAdPolicy, admin: Admin) -> VersionedAdPolicy:
    settings = payload.model_dump(mode="json", exclude={"revision"})
    for key in ("placements", "platforms", "countries"):
        settings[key] = sorted(settings[key])
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            """
            UPDATE snap_ad_policy SET revision = revision + 1, settings = %s
            WHERE singleton AND revision = %s RETURNING revision
            """,
            (Jsonb(settings), payload.revision),
        ).fetchone()
        if row is None:
            raise HTTPException(409, "Advertising settings changed")
        audit(db, admin, "ads.update", None, {"revision": row[0], **settings})
        return VersionedAdPolicy(revision=row[0], **settings)
