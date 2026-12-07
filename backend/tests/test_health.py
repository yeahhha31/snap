from unittest import IsolatedAsyncioTestCase
from unittest.mock import patch

import psycopg
from httpx import ASGITransport, AsyncClient

from app.main import app


class HealthTests(IsolatedAsyncioTestCase):
    async def asyncSetUp(self) -> None:
        self.client = AsyncClient(
            transport=ASGITransport(app=app), base_url="http://test"
        )
        self.addAsyncCleanup(self.client.aclose)

    @patch("app.main.psycopg.connect")
    async def test_liveness_is_independent_of_postgres(self, connect) -> None:
        response = await self.client.get("/health/live")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {"status": "ok"})
        connect.assert_not_called()

    @patch("app.main.psycopg.connect")
    async def test_readiness_checks_postgres(self, connect) -> None:
        response = await self.client.get("/health/ready")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json(), {"status": "ok"})
        connect.return_value.__enter__.return_value.execute.assert_called_once_with(
            "SELECT 1"
        )

    @patch(
        "app.main.psycopg.connect", side_effect=psycopg.OperationalError("sensitive")
    )
    async def test_readiness_hides_database_error(self, connect) -> None:
        response = await self.client.get("/health/ready")

        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json(), {"status": "unavailable"})

    async def test_openapi_documents_unavailable_response(self) -> None:
        response = await self.client.get("/openapi.json")
        readiness = response.json()["paths"]["/health/ready"]["get"]

        self.assertEqual(response.status_code, 200)
        self.assertIn("503", readiness["responses"])
