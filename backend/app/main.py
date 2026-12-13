import psycopg
from fastapi import FastAPI, Request, Response, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel

from .auth import router as auth_router
from .business_accounts import router as business_accounts_router
from .business_attachments import router as business_attachments_router
from .business_payouts import router as business_payouts_router
from .business_schedule import router as business_schedule_router
from .business_tax import router as business_tax_router
from .device_sync import router as device_sync_router
from .ledger import router as ledger_router
from .monetization import router as monetization_router
from .setup import router as setup_router
from .snap_admin import router as snap_admin_router
from .snap_business import router as snap_business_router

app = FastAPI(title="Snap Cloud", version="0.1.0")
app.include_router(auth_router)
app.include_router(setup_router)
app.include_router(ledger_router)
app.include_router(device_sync_router)
app.include_router(monetization_router)
app.include_router(snap_admin_router)
app.include_router(snap_business_router)
app.include_router(business_accounts_router)
app.include_router(business_attachments_router)
app.include_router(business_payouts_router)
app.include_router(business_schedule_router)
app.include_router(business_tax_router)


@app.exception_handler(RequestValidationError)
async def validation_error(
    _request: Request, error: RequestValidationError
) -> JSONResponse:
    details = [
        {key: item[key] for key in ("loc", "msg", "type")} for item in error.errors()
    ]
    return JSONResponse(status_code=422, content={"detail": details})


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
