import unittest

from app.business_tax import estimate_tax


class BusinessTaxTests(unittest.TestCase):
    def test_rounds_half_up_in_minor_units(self):
        self.assertEqual(estimate_tax(100, 50), 1)
        self.assertEqual(estimate_tax(99, 50), 0)
        self.assertEqual(estimate_tax(10005, 1250), 1251)

    def test_zero_and_maximum_are_exact(self):
        self.assertEqual(estimate_tax(10**15, 0), 0)
        self.assertEqual(estimate_tax(10**15, 10000), 10**15)
