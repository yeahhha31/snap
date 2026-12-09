import unittest
from datetime import date

from app.business_schedule import next_due


class ScheduleDatesTests(unittest.TestCase):
    def test_month_end_returns_to_original_day(self):
        first = date(2026, 1, 31)
        february = next_due(first, first, "monthly")
        self.assertEqual(february, date(2026, 2, 28))
        self.assertEqual(next_due(february, first, "monthly"), date(2026, 3, 31))

    def test_yearly_leap_day_and_quarter_cross_the_year(self):
        leap = date(2024, 2, 29)
        self.assertEqual(next_due(date(2027, 2, 28), leap, "yearly"), date(2028, 2, 29))
        first = date(2026, 10, 31)
        self.assertEqual(next_due(first, first, "quarterly"), date(2027, 1, 31))
