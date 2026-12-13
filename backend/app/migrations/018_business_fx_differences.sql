ALTER TABLE snap_business_transfer
    ADD COLUMN carrying_minor bigint
        CHECK (carrying_minor BETWEEN 1 AND 1000000000000000);

CREATE INDEX snap_business_transfer_owner_date_idx
    ON snap_business_transfer(created_by, created_at);
