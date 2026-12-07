import logging
import os
import smtplib
import ssl
import time
from email.message import EmailMessage
from uuid import UUID

import psycopg

from .auth_security import challenge_token

logger = logging.getLogger(__name__)


def send_email(challenge_id: UUID, email: str, purpose: str) -> None:
    token = challenge_token(challenge_id, purpose)
    subject = (
        "Confirm your Snap account"
        if purpose == "register"
        else "Reset your Snap password"
    )
    message = EmailMessage()
    message["From"] = os.environ["SNAP_SMTP_FROM"]
    message["To"] = email
    message["Subject"] = subject
    message["Message-ID"] = f"<{challenge_id}@snap-auth>"
    message.set_content(
        f"{subject}\n\nCode: {token}\n\nThe code expires in 15 minutes."
    )

    with smtplib.SMTP(
        os.environ["SNAP_SMTP_HOST"],
        int(os.environ.get("SNAP_SMTP_PORT", "587")),
        timeout=5,
    ) as smtp:
        secure = os.environ.get("SNAP_SMTP_STARTTLS", "true").lower() == "true"
        if secure:
            smtp.starttls(context=ssl.create_default_context())
        if username := os.environ.get("SNAP_SMTP_USER"):
            if not secure:
                raise RuntimeError("SMTP authentication requires STARTTLS")
            smtp.login(username, os.environ["SNAP_SMTP_PASSWORD"])
        smtp.send_message(message)


def process_one_message() -> bool:
    with psycopg.connect(connect_timeout=3) as db:
        row = db.execute(
            """
            SELECT c.id, c.email, c.purpose, o.attempts
            FROM auth_email_outbox o JOIN auth_email_challenge c ON c.id = o.challenge_id
            WHERE o.next_attempt_at <= now() AND c.expires_at > now()
              AND c.consumed_at IS NULL
            ORDER BY o.next_attempt_at LIMIT 1 FOR UPDATE OF o SKIP LOCKED
            """
        ).fetchone()
        if row is None:
            return False
        challenge_id, email, purpose, attempts = row
        try:
            send_email(challenge_id, email, purpose)
        except OSError, smtplib.SMTPException:
            logger.warning("Authentication email delivery failed; retry scheduled")
            db.execute(
                """
                UPDATE auth_email_outbox SET attempts = attempts + 1,
                    next_attempt_at = now() + make_interval(secs => %s)
                WHERE challenge_id = %s
                """,
                (min(2 ** min(attempts, 8), 300), challenge_id),
            )
        else:
            db.execute(
                "DELETE FROM auth_email_outbox WHERE challenge_id = %s",
                (challenge_id,),
            )
        return True


def cleanup() -> None:
    with psycopg.connect(connect_timeout=3) as db:
        db.execute("DELETE FROM auth_email_challenge WHERE expires_at < now()")
        db.execute("DELETE FROM auth_session WHERE refresh_expires_at < now()")
        db.execute(
            "DELETE FROM auth_rate_limit WHERE window_start < %s",
            (int(time.time()) // 900 - 1,),
        )


def run() -> None:
    logging.basicConfig(level=logging.INFO)
    next_cleanup = 0.0
    while True:
        try:
            if time.monotonic() >= next_cleanup:
                cleanup()
                next_cleanup = time.monotonic() + 60
            if not process_one_message():
                time.sleep(1)
        except psycopg.OperationalError:
            logger.warning("Database unavailable; mail worker will retry")
            time.sleep(3)


if __name__ == "__main__":
    run()
