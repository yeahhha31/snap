CREATE TABLE snap_business_entry (
    id uuid PRIMARY KEY,
    kind text NOT NULL CHECK (kind IN ('revenue', 'expense', 'tax')),
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 1 AND 1000000000000000),
    booked_on date NOT NULL,
    description text NOT NULL CHECK (char_length(description) BETWEEN 1 AND 160),
    created_by uuid NOT NULL REFERENCES snap_user(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT now(),
    voided_at timestamptz
);

CREATE INDEX snap_business_entry_active_date_idx
    ON snap_business_entry(booked_on DESC, created_at DESC, id DESC)
    WHERE voided_at IS NULL;
