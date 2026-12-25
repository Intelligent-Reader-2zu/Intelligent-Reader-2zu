PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS local_document (
  document_id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  format TEXT NOT NULL CHECK (format IN ('pdf','docx','markdown','txt','web_snapshot')),
  local_uri TEXT NOT NULL,
  source_sha256 TEXT NOT NULL,
  current_version_id TEXT,
  state TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);

CREATE TABLE IF NOT EXISTS local_document_version (
  version_id TEXT PRIMARY KEY,
  document_id TEXT NOT NULL REFERENCES local_document(document_id),
  version_token TEXT NOT NULL,
  parser_version TEXT,
  state TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE(document_id, version_token)
);
CREATE INDEX IF NOT EXISTS idx_local_version_doc ON local_document_version(document_id, created_at);

CREATE TABLE IF NOT EXISTS local_page (
  page_id TEXT PRIMARY KEY,
  version_id TEXT NOT NULL REFERENCES local_document_version(version_id),
  page_no INTEGER NOT NULL CHECK(page_no > 0),
  text_content TEXT NOT NULL DEFAULT '',
  UNIQUE(version_id, page_no)
);

CREATE TABLE IF NOT EXISTS local_content_block (
  block_id TEXT PRIMARY KEY,
  page_id TEXT NOT NULL REFERENCES local_page(page_id),
  block_no INTEGER NOT NULL CHECK(block_no >= 0),
  block_type TEXT NOT NULL,
  text_content TEXT NOT NULL DEFAULT '',
  heading_path TEXT NOT NULL DEFAULT '',
  start_offset INTEGER,
  end_offset INTEGER,
  locator_json TEXT NOT NULL DEFAULT '{}',
  UNIQUE(page_id, block_no),
  CHECK(start_offset IS NULL OR end_offset IS NULL OR end_offset >= start_offset)
);
CREATE INDEX IF NOT EXISTS idx_local_block_heading ON local_content_block(heading_path);

CREATE TABLE IF NOT EXISTS local_toc_node (
  node_id TEXT PRIMARY KEY,
  version_id TEXT NOT NULL REFERENCES local_document_version(version_id),
  parent_id TEXT REFERENCES local_toc_node(node_id),
  label TEXT NOT NULL,
  level INTEGER NOT NULL CHECK(level >= 0),
  order_no INTEGER NOT NULL,
  page_no INTEGER,
  UNIQUE(version_id, order_no)
);

CREATE TABLE IF NOT EXISTS local_processing_task (
  task_id TEXT PRIMARY KEY,
  version_id TEXT NOT NULL REFERENCES local_document_version(version_id),
  task_type TEXT NOT NULL CHECK(task_type IN ('parse','ocr','index')),
  state TEXT NOT NULL CHECK(state IN ('queued','processing','parsed','indexed','failed','interrupted','needs_review')),
  progress REAL NOT NULL DEFAULT 0 CHECK(progress >= 0 AND progress <= 1),
  attempt INTEGER NOT NULL DEFAULT 0 CHECK(attempt >= 0),
  checkpoint_json TEXT NOT NULL DEFAULT '{}',
  idempotency_key TEXT NOT NULL UNIQUE,
  error_code TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_local_task_resume ON local_processing_task(state, updated_at);

CREATE TABLE IF NOT EXISTS local_index_chunk (
  chunk_id TEXT PRIMARY KEY,
  version_id TEXT NOT NULL REFERENCES local_document_version(version_id),
  block_id TEXT NOT NULL REFERENCES local_content_block(block_id),
  chunk_no INTEGER NOT NULL,
  chunk_text TEXT NOT NULL,
  locator_json TEXT NOT NULL,
  state TEXT NOT NULL CHECK(state IN ('ready','stale','failed')),
  UNIQUE(version_id, chunk_no)
);
CREATE INDEX IF NOT EXISTS idx_local_chunk_version ON local_index_chunk(version_id, state);
CREATE VIRTUAL TABLE IF NOT EXISTS local_chunk_fts USING fts5(
  chunk_id UNINDEXED, title, heading_path, content,
  tokenize = 'unicode61'
);

CREATE TABLE IF NOT EXISTS local_qa_session (
  session_id TEXT PRIMARY KEY,
  scope_document_id TEXT REFERENCES local_document(document_id),
  title TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS local_qa_message (
  message_id TEXT PRIMARY KEY,
  session_id TEXT NOT NULL REFERENCES local_qa_session(session_id),
  role TEXT NOT NULL CHECK(role IN ('user','assistant','system')),
  body TEXT NOT NULL,
  state TEXT NOT NULL,
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_local_message_session ON local_qa_message(session_id, created_at);

CREATE TABLE IF NOT EXISTS local_citation (
  citation_id TEXT PRIMARY KEY,
  message_id TEXT NOT NULL REFERENCES local_qa_message(message_id),
  version_id TEXT NOT NULL REFERENCES local_document_version(version_id),
  block_id TEXT REFERENCES local_content_block(block_id),
  locator_json TEXT NOT NULL,
  verification_state TEXT NOT NULL CHECK(verification_state IN ('verified','stale','needs_review','rejected'))
);

CREATE TABLE IF NOT EXISTS local_annotation (
  annotation_id TEXT PRIMARY KEY,
  version_id TEXT NOT NULL REFERENCES local_document_version(version_id),
  block_id TEXT REFERENCES local_content_block(block_id),
  selected_text TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL DEFAULT '',
  anchor_json TEXT NOT NULL DEFAULT '{}',
  state TEXT NOT NULL DEFAULT 'active',
  updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS local_note_card (
  note_id TEXT PRIMARY KEY,
  document_id TEXT REFERENCES local_document(document_id),
  version_id TEXT REFERENCES local_document_version(version_id),
  title TEXT NOT NULL DEFAULT '',
  body TEXT NOT NULL,
  anchor_json TEXT NOT NULL DEFAULT '{}',
  revision INTEGER NOT NULL DEFAULT 1,
  sync_state TEXT NOT NULL DEFAULT 'local_only',
  updated_at TEXT NOT NULL,
  deleted_at TEXT
);
CREATE INDEX IF NOT EXISTS idx_local_note_updated ON local_note_card(updated_at);

CREATE TABLE IF NOT EXISTS local_tag (
  tag_id TEXT PRIMARY KEY,
  label TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS local_note_tag (
  note_id TEXT NOT NULL REFERENCES local_note_card(note_id),
  tag_id TEXT NOT NULL REFERENCES local_tag(tag_id),
  PRIMARY KEY(note_id, tag_id)
);

CREATE TABLE IF NOT EXISTS local_reading_progress (
  account_id TEXT NOT NULL,
  document_id TEXT NOT NULL REFERENCES local_document(document_id),
  version_id TEXT REFERENCES local_document_version(version_id),
  location_json TEXT NOT NULL,
  progress REAL NOT NULL DEFAULT 0 CHECK(progress >= 0 AND progress <= 1),
  updated_at TEXT NOT NULL,
  PRIMARY KEY(account_id, document_id)
);

CREATE TABLE IF NOT EXISTS local_sync_outbox (
  event_id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL CHECK(entity_type IN ('progress','note','deletion_marker','document_identity')),
  entity_id TEXT NOT NULL,
  operation TEXT NOT NULL,
  payload_json TEXT NOT NULL,
  idempotency_key TEXT NOT NULL UNIQUE,
  state TEXT NOT NULL DEFAULT 'pending',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_local_outbox_pending ON local_sync_outbox(state, created_at);
