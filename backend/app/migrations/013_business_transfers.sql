CREATE TABLE snap_business_transfer (
    id uuid PRIMARY KEY,
    source_id uuid NOT NULL REFERENCES snap_business_account(id) ON DELETE RESTRICT,
    destination_id uuid NOT NULL REFERENCES snap_business_account(id) ON DELETE RESTRICT,
    amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 1 AND 1000000000000000),
    received_minor bigint NOT NULL CHECK (received_minor BETWEEN 1 AND 1000000000000000),
    created_by uuid NOT NULL REFERENCES snap_user(id) ON DELETE RESTRICT,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK (source_id <> destination_id)
);

CREATE INDEX snap_business_transfer_source_idx ON snap_business_transfer(source_id);
CREATE INDEX snap_business_transfer_destination_idx ON snap_business_transfer(destination_id);
