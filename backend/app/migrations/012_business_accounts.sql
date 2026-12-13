CREATE TABLE snap_business_account (
    id uuid PRIMARY KEY,
    name text NOT NULL CHECK (char_length(btrim(name)) BETWEEN 1 AND 80),
    kind text NOT NULL CHECK (kind IN (
        'bank', 'card', 'cash', 'foreign_currency', 'advertising', 'reserve'
    )),
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    opening_minor bigint NOT NULL CHECK (opening_minor BETWEEN -1000000000000000 AND 1000000000000000),
    created_by uuid NOT NULL REFERENCES snap_user(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX snap_business_account_owner_idx
    ON snap_business_account(created_by, created_at, id);
