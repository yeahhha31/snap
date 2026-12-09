CREATE TABLE financial_account (
    id uuid NOT NULL,
    user_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE CASCADE,
    name text NOT NULL,
    currency text NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    opening_minor bigint NOT NULL,
    PRIMARY KEY (user_id, id)
);

CREATE TABLE financial_operation (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE CASCADE,
    client_id uuid NOT NULL,
    payload jsonb NOT NULL,
    UNIQUE (user_id, client_id),
    UNIQUE (user_id, id)
);
CREATE INDEX financial_operation_history ON financial_operation(user_id, id DESC);

CREATE TABLE financial_posting (
    user_id uuid NOT NULL,
    operation_id bigint NOT NULL,
    account_id uuid NOT NULL,
    amount_minor bigint NOT NULL CHECK (amount_minor <> 0),
    FOREIGN KEY (user_id, operation_id) REFERENCES financial_operation(user_id, id) ON DELETE CASCADE,
    FOREIGN KEY (user_id, account_id) REFERENCES financial_account(user_id, id),
    PRIMARY KEY (user_id, operation_id, account_id)
);
CREATE INDEX financial_posting_account ON financial_posting(user_id, account_id);
