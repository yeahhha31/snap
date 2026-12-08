import unittest

from app.owner import totp_code


class TotpTests(unittest.TestCase):
    def test_rfc_6238_sha1_vectors(self):
        secret = b"12345678901234567890"
        for timestamp, expected in [
            (59, "94287082"),
            (1111111109, "07081804"),
            (20000000000, "65353130"),
        ]:
            with self.subTest(timestamp=timestamp):
                self.assertEqual(totp_code(secret, timestamp // 30, digits=8), expected)
