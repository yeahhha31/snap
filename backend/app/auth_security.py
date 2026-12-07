import base64
import hashlib
import hmac
import os
import secrets
from functools import lru_cache
from threading import BoundedSemaphore
from uuid import UUID

_hash_slots = BoundedSemaphore(2)


def _scrypt(password: str, salt: bytes) -> bytes:
    with _hash_slots:
        return hashlib.scrypt(
            password.encode(), salt=salt, n=2**15, r=8, p=3, maxmem=64 * 1024**2
        )


def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    return f"scrypt-v1:{salt.hex()}:{_scrypt(password, salt).hex()}"


def verify_password(password: str, encoded: str | None) -> bool:
    if encoded is None:
        _scrypt(password, bytes(16))
        return False

    method, salt, digest = encoded.split(":")
    if method != "scrypt-v1":
        return False
    return hmac.compare_digest(_scrypt(password, bytes.fromhex(salt)).hex(), digest)


def create_token() -> str:
    return secrets.token_urlsafe(32)


def token_digest(token: str) -> bytes:
    return hashlib.sha256(token.encode()).digest()


@lru_cache(maxsize=1)
def _email_secret() -> bytes:
    value = os.environ.get("SNAP_EMAIL_TOKEN_SECRET", "").encode()
    if len(value) < 32:
        raise RuntimeError("SNAP_EMAIL_TOKEN_SECRET must have at least 32 bytes")
    return value


def challenge_token(challenge_id: UUID, purpose: str) -> str:
    signature = hmac.digest(
        _email_secret(), f"{purpose}:{challenge_id}".encode(), "sha256"
    )
    encoded = base64.urlsafe_b64encode(signature).decode().rstrip("=")
    return f"{challenge_id}.{encoded}"


def challenge_id_from_token(token: str, purpose: str) -> UUID | None:
    try:
        challenge_id = UUID(token.partition(".")[0])
    except ValueError:
        return None
    if hmac.compare_digest(
        token.encode(), challenge_token(challenge_id, purpose).encode()
    ):
        return challenge_id
    return None
