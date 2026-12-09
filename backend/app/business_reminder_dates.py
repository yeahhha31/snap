from datetime import date, timedelta

from pydantic import BaseModel


class BusinessReminderDates(BaseModel):
    expenses: list[date]
    payouts: list[date]


def read_business_reminder_dates(db, today: date) -> BusinessReminderDates:
    """Return local calendar dates only, with no business amounts or labels."""
    through = today + timedelta(days=30)
    expenses = db.execute(
        """
        SELECT DISTINCT GREATEST(next_on, %s)
        FROM snap_business_expense_schedule
        WHERE NOT paused AND NOT archived AND next_on <= %s
        ORDER BY 1
        """,
        (today, through),
    ).fetchall()
    payouts = db.execute(
        """
        SELECT DISTINCT GREATEST(p.expected_on + 1, %s)
        FROM snap_business_payout p
        LEFT JOIN LATERAL (
            SELECT COALESCE(sum(amount_minor), 0) AS received
            FROM snap_business_payout_receipt WHERE payout_id = p.id
        ) r ON true
        WHERE p.state <> 'cancelled' AND p.expected_on IS NOT NULL
          AND p.expected_on < %s
          AND r.received < p.gross_minor - p.fee_minor - p.withholding_minor
        ORDER BY 1
        """,
        (today, through),
    ).fetchall()
    return BusinessReminderDates(
        expenses=[due for (due,) in expenses],
        payouts=[due for (due,) in payouts],
    )
