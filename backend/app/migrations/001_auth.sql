CREATE TABLE snap_user (
    id uuid PRIMARY KEY,
    email text NOT NULL UNIQUE,
    password_hash text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE auth_email_challenge (
    id uuid PRIMARY KEY,
    email text NOT NULL,
    purpose text NOT NULL CHECK (purpose IN ('register', 'reset')),
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz,
    UNIQUE (email, purpose)
);

CREATE TABLE auth_email_outbox (
    challenge_id uuid PRIMARY KEY REFERENCES auth_email_challenge(id) ON DELETE CASCADE,
    attempts integer NOT NULL DEFAULT 0,
    next_attempt_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE auth_session (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE CASCADE,
    access_digest bytea NOT NULL UNIQUE,
    refresh_digest bytea NOT NULL UNIQUE,
    access_expires_at timestamptz NOT NULL,
    refresh_expires_at timestamptz NOT NULL,
    absolute_expires_at timestamptz NOT NULL
);
CREATE INDEX auth_session_user ON auth_session(user_id);

CREATE TABLE auth_rate_limit (
    bucket bytea NOT NULL,
    window_start bigint NOT NULL,
    attempts integer NOT NULL,
    PRIMARY KEY (bucket, window_start)
);
