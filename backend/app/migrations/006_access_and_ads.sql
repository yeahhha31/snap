CREATE TABLE snap_owner (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    user_id uuid UNIQUE NOT NULL REFERENCES snap_user(id) ON DELETE RESTRICT,
    last_totp_step bigint NOT NULL DEFAULT -1
);

CREATE TABLE admin_step_up (
    token_digest bytea PRIMARY KEY,
    access_digest bytea NOT NULL REFERENCES auth_session(access_digest)
        ON UPDATE CASCADE ON DELETE CASCADE,
    user_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE CASCADE,
    expires_at timestamptz NOT NULL
);
CREATE INDEX admin_step_up_owner_idx ON admin_step_up(user_id);
CREATE INDEX admin_step_up_access_idx ON admin_step_up(access_digest);

CREATE TABLE plus_entitlement (
    id uuid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE CASCADE,
    source text NOT NULL CHECK (source IN
        ('app_store', 'google_play', 'web', 'trial', 'gift', 'promo', 'referral')),
    starts_at timestamptz NOT NULL,
    ends_at timestamptz CHECK (ends_at IS NULL OR ends_at > starts_at),
    reason text NOT NULL CHECK (char_length(reason) <= 400),
    granted_by uuid REFERENCES snap_user(id) ON DELETE SET NULL,
    revoked_at timestamptz,
    CHECK (ends_at IS NOT NULL OR source = 'gift')
);
CREATE INDEX plus_entitlement_user_idx ON plus_entitlement(user_id);

CREATE TABLE snap_ad_policy (
    singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
    revision bigint NOT NULL DEFAULT 0,
    settings jsonb NOT NULL
);

INSERT INTO snap_ad_policy(settings) VALUES (
  '{"enabled":true,"native":true,"interstitial":true,"rewarded":true,
    "history_every":12,"minimum_interval_minutes":7,
    "placements":["home","history","analytics","goals","debts","payments"]}'::jsonb
);

CREATE TABLE admin_audit (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    happened_at timestamptz NOT NULL DEFAULT now(),
    actor_id uuid NOT NULL REFERENCES snap_user(id) ON DELETE RESTRICT,
    action text NOT NULL,
    target_id uuid,
    detail jsonb NOT NULL
);
