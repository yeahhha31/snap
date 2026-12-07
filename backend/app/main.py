import psycopg
from fastapi import FastAPI, Response, status
from pydantic import BaseModel

app = FastAPI(title="Snap Cloud", version="0.1.0")


class HealthStatus(BaseModel):
    status: str


@app.get("/health/live", response_model=HealthStatus, tags=["health"])
def liveness() -> HealthStatus:
    return HealthStatus(status="ok")


@app.get(
    "/health/ready",
    response_model=HealthStatus,
    responses={
        status.HTTP_503_SERVICE_UNAVAILABLE: {
            "model": HealthStatus,
            "description": "PostgreSQL is unavailable",
        }
    },
    tags=["health"],
)
def readiness(response: Response) -> HealthStatus:
    try:
        # libpq reads the PG* connection settings supplied by Compose.
        with psycopg.connect(
            connect_timeout=2, options="-c statement_timeout=1500"
        ) as db:
            db.execute("SELECT 1")
    except psycopg.OperationalError:
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
        return HealthStatus(status="unavailable")
    return HealthStatus(status="ok")
