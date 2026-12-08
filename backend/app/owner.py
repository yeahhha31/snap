"""Provision the first Owner from a trusted server shell after account verification."""

import argparse
import base64
import binascii
import hashlib
import hmac
import os
from uuid import UUID

import psycopg


def configured_secret() -> bytes | None:
    encoded = os.getenv("SNAP_OWNER_TOTP_SECRET", "").strip().upper()
    try:
        secret = base64.b32decode(encoded + "=" * (-len(encoded) % 8))
    except binascii.Error:
        return None
    return secret if len(secret) >= 20 else None


def totp_code(secret: bytes, step: int, digits: int = 6) -> str:
    """HOTP truncation with the RFC 6238 30-second counter supplied by caller."""
    digest = hmac.new(secret, step.to_bytes(8, "big"), hashlib.sha1).digest()
    offset = digest[-1] & 15
    value = int.from_bytes(digest[offset : offset + 4], "big") & 0x7FFFFFFF
    return f"{value % 10**digits:0{digits}d}"


def provision(user_id: UUID) -> None:
    if configured_secret() is None:
        raise SystemExit("Configure the Owner authenticator first.")
    with psycopg.connect(connect_timeout=3) as db:
        try:
            created = db.execute(
                """
                INSERT INTO snap_owner (user_id)
                VALUES (%s)
                ON CONFLICT (singleton) DO NOTHING
                RETURNING user_id
                """,
                (user_id,),
            ).fetchone()
        except psycopg.errors.ForeignKeyViolation:
            raise SystemExit("Register and verify this Snap account first.") from None
        if created is None:
            current = db.execute(
                "SELECT user_id FROM snap_owner WHERE singleton"
            ).fetchone()
            if current is None or current[0] != user_id:
                raise SystemExit("Owner is already configured.")
    print("Owner is configured.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("account_id", type=UUID)
    provision(parser.parse_args().account_id)
