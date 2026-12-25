CREATE TABLE user_preferences (
    user_id BIGINT PRIMARY KEY REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    searchable BOOLEAN NOT NULL DEFAULT TRUE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE friend_requests (
    request_id UUID PRIMARY KEY,
    from_user_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    to_user_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    status VARCHAR(16) NOT NULL DEFAULT 'PENDING',
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    responded_at TIMESTAMPTZ,
    CONSTRAINT friend_request_not_self CHECK (from_user_id <> to_user_id),
    CONSTRAINT friend_request_status_valid
        CHECK (status IN ('PENDING', 'ACCEPTED', 'REJECTED', 'CANCELED'))
);

CREATE UNIQUE INDEX friend_request_pending_pair_uniq
    ON friend_requests (from_user_id, to_user_id)
    WHERE status = 'PENDING';
CREATE INDEX friend_request_inbox_idx
    ON friend_requests (to_user_id, created_at DESC)
    WHERE status = 'PENDING';
CREATE INDEX friend_request_outbox_idx
    ON friend_requests (from_user_id, created_at DESC)
    WHERE status = 'PENDING';

CREATE TABLE friendships (
    friendship_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_low_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    user_high_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT friendship_ordered_pair CHECK (user_low_id < user_high_id),
    CONSTRAINT friendship_pair_uniq UNIQUE (user_low_id, user_high_id)
);
CREATE INDEX friendship_high_user_idx ON friendships (user_high_id, user_low_id);

CREATE TABLE user_blocks (
    block_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    blocker_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    blocked_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT user_block_not_self CHECK (blocker_id <> blocked_id),
    CONSTRAINT user_block_pair_uniq UNIQUE (blocker_id, blocked_id)
);
CREATE INDEX user_block_reverse_idx ON user_blocks (blocked_id, blocker_id);

CREATE TABLE conversations (
    conversation_id UUID PRIMARY KEY,
    user_low_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    user_high_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT conversation_ordered_pair CHECK (user_low_id < user_high_id),
    CONSTRAINT conversation_pair_uniq UNIQUE (user_low_id, user_high_id)
);

CREATE TABLE conversation_members (
    conversation_id UUID NOT NULL REFERENCES conversations (conversation_id) ON DELETE CASCADE,
    user_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    last_read_sequence BIGINT NOT NULL DEFAULT 0,
    joined_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (conversation_id, user_id)
);

CREATE TABLE chat_messages (
    message_id UUID PRIMARY KEY,
    conversation_id UUID NOT NULL REFERENCES conversations (conversation_id) ON DELETE CASCADE,
    sequence BIGINT GENERATED ALWAYS AS IDENTITY,
    sender_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    client_message_id UUID NOT NULL,
    body VARCHAR(4000) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT chat_message_nonblank CHECK (length(btrim(body)) > 0),
    CONSTRAINT chat_message_sender_idempotency_uniq UNIQUE (sender_id, client_message_id),
    CONSTRAINT chat_message_conversation_sequence_uniq UNIQUE (conversation_id, sequence)
);
CREATE INDEX chat_message_history_idx
    ON chat_messages (conversation_id, sequence DESC);
CREATE INDEX chat_message_sender_idx
    ON chat_messages (sender_id, created_at DESC);

CREATE TABLE note_shares (
    share_id UUID PRIMARY KEY,
    owner_user_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    recipient_user_id BIGINT NOT NULL REFERENCES public.accounts_user (id) ON DELETE CASCADE,
    note_id UUID NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ,
    CONSTRAINT note_share_not_self CHECK (owner_user_id <> recipient_user_id)
);
CREATE INDEX note_share_owner_idx
    ON note_shares (owner_user_id, created_at DESC);
CREATE INDEX note_share_recipient_expiry_idx
    ON note_shares (recipient_user_id, expires_at DESC)
    WHERE revoked_at IS NULL;
