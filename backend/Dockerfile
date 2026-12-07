FROM python:3.14-slim AS base

ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /app

FROM base AS dependencies

COPY requirements.txt .
RUN python -m venv /opt/snap-venv \
    && /opt/snap-venv/bin/python -m pip install --no-cache-dir -r requirements.txt

FROM dependencies AS test

ENV PATH="/opt/snap-venv/bin:${PATH}"
COPY requirements-dev.txt pyproject.toml ./
RUN python -m pip install --no-cache-dir -r requirements-dev.txt
COPY app/ ./app/
COPY tests/ ./tests/
USER 10001:10001
CMD ["sh", "-ec", "ruff check --no-cache . && ruff format --check --no-cache . && python -m unittest discover -s tests -v"]

FROM base AS runtime

COPY --from=dependencies /opt/snap-venv /opt/snap-venv
COPY app/ ./app/
USER 10001:10001
EXPOSE 8000
CMD ["/opt/snap-venv/bin/python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
