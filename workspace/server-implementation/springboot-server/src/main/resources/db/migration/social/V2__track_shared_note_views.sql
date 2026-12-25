CREATE TABLE shared_note_views (
    share_id UUID NOT NULL REFERENCES note_shares (share_id) ON DELETE CASCADE,
    recipient_user_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    last_viewed_revision INTEGER NOT NULL,
    last_viewed_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (share_id, recipient_user_id)
);
