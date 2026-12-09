CREATE TABLE snap_setup (
    user_id uuid PRIMARY KEY REFERENCES snap_user(id) ON DELETE CASCADE,
    draft jsonb NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);
