ALTER TABLE financial_account
    ADD COLUMN archived boolean NOT NULL DEFAULT false,
    ADD COLUMN account_type text NOT NULL DEFAULT 'custom'
        CHECK (account_type IN ('cash', 'card', 'bank', 'saving', 'wallet', 'custom')),
    ADD COLUMN include_in_balance boolean NOT NULL DEFAULT true,
    ADD COLUMN include_in_budget boolean NOT NULL DEFAULT true,
    ADD COLUMN creation_payload jsonb;

UPDATE financial_account
SET creation_payload = jsonb_build_object(
    'id', id, 'name', name, 'currency', currency, 'opening_minor', opening_minor,
    'archived', false, 'account_type', 'custom', 'include_in_balance', true, 'include_in_budget', true
);
ALTER TABLE financial_account ALTER COLUMN creation_payload SET NOT NULL;
