CREATE TABLE snap_business_payout (
    id uuid PRIMARY KEY,
    source text NOT NULL CHECK (char_length(source) BETWEEN 1 AND 120),
    period_start date NOT NULL,
    period_end date NOT NULL CHECK (period_end >= period_start),
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    gross_minor bigint NOT NULL CHECK (gross_minor BETWEEN 1 AND 1000000000000000),
    fee_minor bigint NOT NULL CHECK (fee_minor >= 0),
    withholding_minor bigint NOT NULL CHECK (withholding_minor >= 0),
    expected_on date,
    destination text CHECK (char_length(destination) BETWEEN 1 AND 120),
    state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'processing', 'cancelled')),
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (fee_minor <= gross_minor
       AND withholding_minor < gross_minor - fee_minor)
);

CREATE INDEX snap_business_payout_period_idx
    ON snap_business_payout(period_end DESC, created_at DESC, id DESC);

CREATE TABLE snap_business_payout_receipt (
    id uuid PRIMARY KEY,
    payout_id uuid NOT NULL REFERENCES snap_business_payout(id) ON DELETE RESTRICT,
    amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 1 AND 1000000000000000),
    received_on date NOT NULL
);

CREATE INDEX snap_business_payout_receipt_parent_idx
    ON snap_business_payout_receipt(payout_id);
CREATE INDEX snap_business_payout_receipt_received_idx
    ON snap_business_payout_receipt(received_on);
