ALTER TABLE snap_business_entry
    ADD COLUMN expense_category text,
    ADD COLUMN custom_category text,
    ADD CHECK (expense_category IS NULL OR (
        kind = 'expense' AND expense_category IN (
            'development', 'programmers', 'development_tools', 'servers',
            'databases', 'storage', 'backups', 'advertising', 'promotion',
            'creators', 'staff', 'subscriptions', 'app_store', 'google_play',
            'legal', 'accounting', 'domain', 'website', 'equipment', 'bank_fees',
            'custom'
        )
    )),
    ADD CHECK (
        CASE WHEN expense_category = 'custom'
             THEN custom_category IS NOT NULL AND char_length(custom_category) BETWEEN 1 AND 60
             ELSE custom_category IS NULL
        END
    );

CREATE INDEX snap_business_entry_category_date_idx
    ON snap_business_entry(expense_category, booked_on DESC)
    WHERE voided_at IS NULL AND kind = 'expense';
