-- PostgreSQL 14+ logical schema draft; execute only after team review.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE account (
  account_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  searchable BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE device (
  device_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id UUID NOT NULL REFERENCES account(account_id),
  platform TEXT NOT NULL CHECK(platform IN ('windows','macos','linux','android','ios')),
  last_seen_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ
);
CREATE INDEX idx_device_account ON device(account_id);

CREATE TABLE document_identity (
  account_id UUID NOT NULL REFERENCES account(account_id),
  sync_document_id UUID NOT NULL,
  version_token TEXT NOT NULL,
  bound_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY(account_id, sync_document_id)
);
CREATE INDEX idx_document_identity_token ON document_identity(account_id, version_token);

CREATE TABLE synced_progress (
  account_id UUID NOT NULL REFERENCES account(account_id),
  sync_document_id UUID NOT NULL,
  location_json JSONB NOT NULL,
  progress NUMERIC(5,4) NOT NULL DEFAULT 0 CHECK(progress BETWEEN 0 AND 1),
  updated_at TIMESTAMPTZ NOT NULL,
  PRIMARY KEY(account_id, sync_document_id),
  FOREIGN KEY(account_id, sync_document_id) REFERENCES document_identity(account_id, sync_document_id)
);

CREATE TABLE synced_note (
  account_id UUID NOT NULL REFERENCES account(account_id),
  note_id UUID NOT NULL,
  sync_document_id UUID,
  title TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL,
  anchor_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  revision BIGINT NOT NULL DEFAULT 1 CHECK(revision > 0),
  updated_at TIMESTAMPTZ NOT NULL,
  deleted_at TIMESTAMPTZ,
  PRIMARY KEY(account_id, note_id),
  FOREIGN KEY(account_id, sync_document_id) REFERENCES document_identity(account_id, sync_document_id)
);
CREATE INDEX idx_synced_note_updated ON synced_note(account_id, updated_at);

CREATE TABLE deletion_marker (
  marker_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id UUID NOT NULL REFERENCES account(account_id),
  entity_type TEXT NOT NULL CHECK(entity_type IN ('document','note','annotation')),
  entity_id UUID NOT NULL,
  deleted_at TIMESTAMPTZ NOT NULL,
  UNIQUE(account_id, entity_type, entity_id)
);
CREATE INDEX idx_deletion_marker_account ON deletion_marker(account_id, deleted_at);

CREATE TABLE friend_request (
  request_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  requester_id UUID NOT NULL REFERENCES account(account_id),
  recipient_id UUID NOT NULL REFERENCES account(account_id),
  state TEXT NOT NULL CHECK(state IN ('pending','accepted','rejected','cancelled')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  decided_at TIMESTAMPTZ,
  CHECK(requester_id <> recipient_id)
);
CREATE UNIQUE INDEX uq_friend_request_pending ON friend_request(requester_id, recipient_id) WHERE state='pending';

CREATE TABLE friendship (
  account_low UUID NOT NULL REFERENCES account(account_id),
  account_high UUID NOT NULL REFERENCES account(account_id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY(account_low, account_high),
  CHECK(account_low < account_high)
);

CREATE TABLE share_link (
  share_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_account_id UUID NOT NULL REFERENCES account(account_id),
  token_hash TEXT NOT NULL UNIQUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ NOT NULL,
  revoked_at TIMESTAMPTZ,
  CHECK(expires_at > created_at)
);
CREATE INDEX idx_share_owner_expiry ON share_link(owner_account_id, expires_at);

CREATE TABLE share_link_item (
  share_id UUID NOT NULL REFERENCES share_link(share_id),
  owner_account_id UUID NOT NULL REFERENCES account(account_id),
  note_id UUID NOT NULL,
  PRIMARY KEY(share_id, note_id),
  FOREIGN KEY(owner_account_id, note_id) REFERENCES synced_note(account_id, note_id)
);

CREATE TABLE workspace (
  workspace_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_account_id UUID NOT NULL REFERENCES account(account_id),
  title TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE workspace_member (
  workspace_id UUID NOT NULL REFERENCES workspace(workspace_id),
  account_id UUID NOT NULL REFERENCES account(account_id),
  role TEXT NOT NULL CHECK(role IN ('owner','admin','member')),
  access_level TEXT NOT NULL CHECK(access_level IN ('read_only','write')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY(workspace_id, account_id)
);
CREATE TABLE workspace_item (
  item_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id UUID NOT NULL REFERENCES workspace(workspace_id),
  item_type TEXT NOT NULL,
  resource_ref TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_by UUID NOT NULL REFERENCES account(account_id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_workspace_item_workspace ON workspace_item(workspace_id, updated_at);

CREATE TABLE audit_event (
  event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id UUID REFERENCES account(account_id),
  event_type TEXT NOT NULL,
  resource_ref TEXT,
  details_redacted JSONB NOT NULL DEFAULT '{}'::jsonb,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_audit_event_time ON audit_event(occurred_at);
