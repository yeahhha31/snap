import unittest
from datetime import date
from uuid import uuid4

from pydantic import ValidationError

from app.business_payouts import PayoutInput, payout_status


class PayoutTests(unittest.TestCase):
    def test_payout_statuses(self):
        for state, received, overdue, expected in [
            ("pending", 0, False, "pending"),
            ("processing", 0, False, "processing"),
            ("processing", 0, True, "delayed"),
            ("processing", 25, True, "partial"),
            ("pending", 100, False, "received"),
            ("cancelled", 25, False, "cancelled"),
        ]:
            with self.subTest(state=state, received=received, overdue=overdue):
                self.assertEqual(payout_status(state, 100, received, overdue), expected)

    def test_net_amount_and_period_are_validated_in_minor_units(self):
        payload = dict(
            id=uuid4(),
            source="Synthetic marketplace",
            period_start=date(2026, 12, 1),
            period_end=date(2026, 12, 9),
            currency="EUR",
            gross_minor=1001,
            fee_minor=101,
            withholding_minor=20,
        )
        self.assertEqual(PayoutInput(**payload).net_minor, 880)
        with self.assertRaises(ValidationError):
            PayoutInput(**{**payload, "withholding_minor": 900})
        with self.assertRaises(ValidationError):
            PayoutInput(**{**payload, "period_end": date(2026, 11, 30)})
