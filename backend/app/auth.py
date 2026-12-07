import time
from datetime import datetime
from email.headerregistry import Address
from uuid import UUID, uuid4

import psycopg
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field, SecretStr, field_validator

from .auth_security import (
    challenge_id_from_token,
    create_token,
    hash_password,
    token_digest,
    verify_password,
)

router = APIRouter(prefix="/api/v1/auth", tags=["auth"])
bearer = HTTPBearer(auto_error=False)


class EmailPayload(BaseModel):
    email: str = Field(max_length=254)

    @field_validator("email")
    @classmethod
    def validate_email(cls, value: str) -> str:
        value = value.strip().lower()
        try:
            address = Address(addr_spec=value)
        except (ValueError, IndexError) as error:
            raise ValueError("Invalid email") from error
        if not address.username or "." not in address.domain or not value.isascii():
            raise ValueError("Invalid email")
        return address.addr_spec


class PasswordPayload(BaseModel):
    password: SecretStr

    @field_validator("password")
    @classmethod
    def validate_password(cls, value: SecretStr) -> SecretStr:
        if not 12 <= len(value.get_secret_value()) <= 128:
            raise ValueError("Password must contain 12–128 characters")
        return value


class LoginPayload(EmailPayload, PasswordPayload):
    pass


class ChallengePayload(PasswordPayload):
    token: str = Field(min_length=30, max_length=128)


class RefreshPayload(BaseModel):
    refresh_token: str = Field(min_length=30, max_length=128)


class Account(BaseModel):
    id: UUID
    email: str


class Session(BaseModel):
    access_token: str
    refresh_token: str
    expires_at: datetime


def limit(request: Request, action: str, identity: str, attempts: int) -> None:
    address = request.client.host if request.client else "unknown"
    window = int(time.time()) // 900
    with psycopg.connect(connect_timeout=3) as db:
        for scope, value, maximum in (
            ("ip", address, 60),
            ("identity", identity, attempts),
        ):
            bucket = token_digest(f"{action}:{scope}:{value}")
            result = db.execute(
                """
                INSERT INTO auth_rate_limit (bucket, window_start, attempts)
                VALUES (%s, %s, 1)
                ON CONFLICT (bucket, window_start)
                DO UPDATE SET attempts = auth_rate_limit.attempts + 1
                WHERE auth_rate_limit.attempts < %s
                RETURNING attempts
                """,
                (bucket, window, maximum),
            ).fetchone()
            if result is None:
                db.commit()
                raise HTTPException(
                    429, "Too many attempts", headers={"Retry-After": "900"}
                )


def request_challenge(payload: EmailPayload, request: Request, purpose: str) -> None:
    limit(request, purpose, payload.email, 5)
    email = payload.email
    with psycopg.connect(connect_timeout=3) as db:
        db.execute(
            "SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))",
            (f"snap-auth:{purpose}:{email}",),
        )
        account = db.execute(
            "SELECT 1 FROM snap_user WHERE email = %s", (email,)
        ).fetchone()
        if (purpose == "register") == (account is not None):
            return
        recent = db.execute(
            """
            SELECT 1 FROM auth_email_challenge
            WHERE email = %s AND purpose = %s AND consumed_at IS NULL
              AND expires_at > now() + interval '14 minutes'
            """,
            (email, purpose),
        ).fetchone()
        if recent:
            return

        db.execute(
            "DELETE FROM auth_email_challenge WHERE email = %s AND purpose = %s",
            (email, purpose),
        )
        challenge = uuid4()
        db.execute(
            """
            INSERT INTO auth_email_challenge (id, email, purpose, expires_at)
            VALUES (%s, %s, %s, now() + interval '15 minutes')
            """,
            (challenge, email, purpose),
        )
        db.execute(
            "INSERT INTO auth_email_outbox (challenge_id) VALUES (%s)", (challenge,)
        )


def claim_challenge(db: psycopg.Connection, token: str, purpose: str) -> str:
    challenge = challenge_id_from_token(token, purpose)
    row = db.execute(
        """
        UPDATE auth_email_challenge SET consumed_at = now()
        WHERE id = %s AND purpose = %s
          AND consumed_at IS NULL AND expires_at > now()
        RETURNING email
        """,
        (challenge, purpose),
    ).fetchone()
    if row is None:
        raise HTTPException(400, "Invalid or expired confirmation code")
    return row[0]


def session_tokens(response: Response) -> tuple[str, str]:
    response.headers["Cache-Control"] = "no-store"
    return create_token(), create_token()


@router.post("/register", status_code=202)
def register(payload: EmailPayload, request: Request) -> None:
    request_challenge(payload, request, "register")


@router.post("/register/confirm", status_code=201)
def confirm_registration(payload: ChallengePayload, request: Request) -> Account:
    limit(request, "confirm-registration", payload.token, 5)
    with psycopg.connect(connect_timeout=3) as db:
        email = claim_challenge(db, payload.token, "register")
        row = db.execute(
            """
            INSERT INTO snap_user (id, email, password_hash) VALUES (%s, %s, %s)
            ON CONFLICT (email) DO NOTHING RETURNING id
            """,
            (uuid4(), email, hash_password(payload.password.get_secret_value())),
        ).fetchone()
        if row is None:
            raise HTTPException(400, "Invalid or expired confirmation code")
    return Account(id=row[0], email=email)


@router.post("/password/reset", status_code=202)
def reset_password(payload: EmailPayload, request: Request) -> None:
    request_challenge(payload, request, "reset")


@router.post("/password/reset/confirm", status_code=204)
def confirm_reset(payload: ChallengePayload, request: Request) -> None:
    limit(request, "confirm-reset", payload.token, 5)
    with psycopg.connect(connect_timeout=3) as db:
        email = claim_challenge(db, payload.token, "reset")
        account = db.execute(
            "UPDATE snap_user SET password_hash = %s WHERE email = %s RETURNING id",
            (hash_password(payload.password.get_secret_value()), email),
        ).fetchone()
        if account:
            db.execute("DELETE FROM auth_session WHERE user_id = %s", (account[0],))


@router.post("/login")
def login(payload: LoginPayload, request: Request, response: Response) -> Session:
    limit(request, "login", payload.email, 12)
    with psycopg.connect(connect_timeout=3) as db:
        account = db.execute(
            "SELECT id, password_hash FROM snap_user WHERE email = %s FOR UPDATE",
            (payload.email,),
        ).fetchone()
        if not verify_password(
            payload.password.get_secret_value(), account[1] if account else None
        ):
            raise HTTPException(401, "Invalid email or password")

        access, refresh = session_tokens(response)
        expires = db.execute(
            """
            INSERT INTO auth_session
                (id, user_id, access_digest, refresh_digest, access_expires_at,
                 refresh_expires_at, absolute_expires_at)
            VALUES (%s, %s, %s, %s, now() + interval '15 minutes',
                    now() + interval '30 days', now() + interval '90 days')
            RETURNING access_expires_at
            """,
            (uuid4(), account[0], token_digest(access), token_digest(refresh)),
        ).fetchone()[0]
    return Session(access_token=access, refresh_token=refresh, expires_at=expires)


@router.post("/session/refresh")
def refresh_session(
    payload: RefreshPayload, request: Request, response: Response
) -> Session:
    limit(request, "refresh", request.client.host if request.client else "unknown", 60)
    access, refresh = session_tokens(response)
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            """
            UPDATE auth_session SET access_digest = %s, refresh_digest = %s,
                access_expires_at = LEAST(now() + interval '15 minutes', absolute_expires_at),
                refresh_expires_at = LEAST(now() + interval '30 days', absolute_expires_at)
            WHERE refresh_digest = %s AND refresh_expires_at > now()
            RETURNING access_expires_at
            """,
            (
                token_digest(access),
                token_digest(refresh),
                token_digest(payload.refresh_token),
            ),
        ).fetchone()
        if row is None:
            raise HTTPException(401, "Invalid session")
    return Session(access_token=access, refresh_token=refresh, expires_at=row[0])


@router.post("/session/logout", status_code=204)
def logout(payload: RefreshPayload) -> None:
    with psycopg.connect(connect_timeout=3) as db:
        db.execute(
            "DELETE FROM auth_session WHERE refresh_digest = %s",
            (token_digest(payload.refresh_token),),
        )


async def current_account(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer),
) -> Account:
    if credentials is None or not 30 <= len(credentials.credentials) <= 128:
        raise HTTPException(401, "Invalid session")
    async with await psycopg.AsyncConnection.connect(connect_timeout=3) as db:
        cursor = await db.execute(
            """
            SELECT u.id, u.email FROM auth_session s
            JOIN snap_user u ON u.id = s.user_id
            WHERE s.access_digest = %s AND s.access_expires_at > now()
            """,
            (token_digest(credentials.credentials),),
        )
        row = await cursor.fetchone()
        if row is None:
            raise HTTPException(401, "Invalid session")
    return Account(id=row[0], email=row[1])


@router.get("/me")
async def account_details(
    response: Response, account: Account = Depends(current_account)
) -> Account:
    response.headers["Cache-Control"] = "no-store"
    return account
