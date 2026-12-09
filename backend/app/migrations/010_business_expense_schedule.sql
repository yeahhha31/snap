CREATE TABLE snap_business_expense_schedule (
    id uuid PRIMARY KEY,
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 1 AND 1000000000000000),
    description text NOT NULL CHECK (char_length(description) BETWEEN 1 AND 160),
    expense_category text,
    custom_category text,
    cadence text NOT NULL CHECK (cadence IN ('weekly', 'monthly', 'quarterly', 'yearly')),
    first_on date NOT NULL,
    next_on date NOT NULL CHECK (next_on >= first_on),
    automatic boolean NOT NULL DEFAULT false,
    paused boolean NOT NULL DEFAULT false,
    archived boolean NOT NULL DEFAULT false
);

CREATE INDEX snap_business_expense_schedule_due_idx
    ON snap_business_expense_schedule(next_on) WHERE automatic AND NOT paused AND NOT archived;

CREATE TABLE snap_business_expense_occurrence (
    schedule_id uuid NOT NULL REFERENCES snap_business_expense_schedule(id),
    due_on date NOT NULL,
    action text NOT NULL CHECK (action IN ('record', 'skip')),
    entry_id uuid UNIQUE REFERENCES snap_business_entry(id),
    CHECK ((action = 'record') = (entry_id IS NOT NULL)),
    PRIMARY KEY (schedule_id, due_on)
);
