class MarkdownNote {
  const MarkdownNote({
    required this.id,
    required this.title,
    required this.contentMarkdown,
    required this.createdAt,
    required this.updatedAt,
    required this.baseRevision,
    this.syncState = 'synced',
  });

  final String id;
  final String title;
  final String contentMarkdown;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int baseRevision;
  final String syncState;

  factory MarkdownNote.fromMap(Map<String, Object?> row) {
    return MarkdownNote(
      id: row['note_id']! as String,
      title: row['title']! as String,
      contentMarkdown: row['content_markdown']! as String,
      createdAt: DateTime.parse(row['created_at']! as String),
      updatedAt: DateTime.parse(row['updated_at']! as String),
      baseRevision: row['base_revision']! as int,
      syncState: row['sync_state'] as String? ?? 'synced',
    );
  }
}
