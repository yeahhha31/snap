ALTER TABLE snap_business_expense_schedule
    ADD COLUMN account_id uuid,
    ADD COLUMN account_owner_id uuid,
    ADD CONSTRAINT snap_business_schedule_account_pair
        CHECK ((account_id IS NULL) = (account_owner_id IS NULL)),
    ADD CONSTRAINT snap_business_schedule_account_owner_currency_fk
        FOREIGN KEY (account_id, account_owner_id, currency)
        REFERENCES snap_business_account(id, created_by, currency)
        ON DELETE RESTRICT;
