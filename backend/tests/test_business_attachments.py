import base64
import unittest
from uuid import uuid4

from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient

from app.business_attachments import MAX_BODY, MAX_BYTES, Upload, decode_upload, router
from app.snap_admin import owner_only


class AttachmentValidationTests(unittest.TestCase):
    def test_allowed_file_types_and_exact_size_limit(self):
        for name, mime, content in (
            ("Чек.PDF", "application/pdf", b"%PDF-1.7"),
            ("receipt.JPEG", "image/jpeg", b"\xff\xd8\xff"),
            ("receipt.png", "image/png", b"\x89PNG\r\n\x1a\n"),
        ):
            with self.subTest(name=name):
                self.assertEqual(self.decode(name, content), (mime, content))
        exact = b"%PDF-" + bytes(MAX_BYTES - 5)
        self.assertEqual(self.decode("receipt.pdf", exact)[1], exact)

    def test_rejects_bad_names_types_and_content(self):
        for name, data, status in (
            ("../receipt.pdf", b"%PDF-", 422),
            ("bad\u202ename.pdf", b"%PDF-", 422),
            ("receipt.svg", b"<svg>", 415),
            ("receipt.pdf", b"not a PDF", 415),
            ("receipt.pdf", b"", 415),
            ("receipt.pdf", b"%PDF-" + bytes(MAX_BYTES - 4), 413),
        ):
            with self.subTest(name=name, status=status):
                with self.assertRaises(HTTPException) as error:
                    self.decode(name, data)
                self.assertEqual(error.exception.status_code, status)

    def test_rejects_invalid_base64(self):
        with self.assertRaises(HTTPException) as error:
            decode_upload(Upload(filename="receipt.pdf", data="%%%"))
        self.assertEqual(error.exception.status_code, 422)

    @staticmethod
    def decode(name, data):
        return decode_upload(
            Upload(filename=name, data=base64.b64encode(data).decode())
        )


class AttachmentUploadBodyTests(unittest.TestCase):
    def setUp(self):
        app = FastAPI()
        app.include_router(router)
        app.dependency_overrides[owner_only] = uuid4
        self.client = TestClient(app)
        self.url = f"/api/v1/admin/business/entries/{uuid4()}/attachments/{uuid4()}"

    def test_rejects_oversize_stream_and_invalid_json_before_database(self):
        def chunks():
            yield b"x" * MAX_BODY
            yield b"x"

        self.assertEqual(self.client.put(self.url, content=chunks()).status_code, 413)
        self.assertEqual(self.client.put(self.url, content=b"{").status_code, 422)
