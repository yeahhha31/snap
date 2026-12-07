from pathlib import Path

import psycopg


def migrate() -> None:
    with psycopg.connect(connect_timeout=5) as db:
        db.execute("SELECT pg_advisory_xact_lock(617206105)")
        db.execute(
            """
            CREATE TABLE IF NOT EXISTS snap_schema_migration (
                version text PRIMARY KEY,
                applied_at timestamptz NOT NULL DEFAULT now()
            )
            """
        )
        applied = {
            row[0] for row in db.execute("SELECT version FROM snap_schema_migration")
        }
        for migration in sorted(Path(__file__).with_name("migrations").glob("*.sql")):
            if migration.name not in applied:
                db.execute(migration.read_text(encoding="utf-8"))
                db.execute(
                    "INSERT INTO snap_schema_migration (version) VALUES (%s)",
                    (migration.name,),
                )


if __name__ == "__main__":
    migrate()
