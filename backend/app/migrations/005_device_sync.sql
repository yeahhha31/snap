CREATE TABLE device_ledger_version (
    user_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE CASCADE,
    revision bigint NOT NULL CHECK (revision > 0),
    snapshot jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, revision)
);
