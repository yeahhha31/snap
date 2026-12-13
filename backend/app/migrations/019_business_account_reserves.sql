CREATE TABLE snap_business_account_reserve (
    id uuid PRIMARY KEY,
    account_id uuid NOT NULL REFERENCES snap_business_account(id) ON DELETE RESTRICT,
    amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 1 AND 1000000000000000),
    name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 80),
    created_at timestamptz NOT NULL DEFAULT now(),
    released_at timestamptz
);

CREATE INDEX snap_business_account_reserve_active_idx
    ON snap_business_account_reserve(account_id, created_at, id)
    WHERE released_at IS NULL;
