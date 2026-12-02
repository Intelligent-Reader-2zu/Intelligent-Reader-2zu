class NoteFolder {
  const NoteFolder({required this.id, required this.name, this.parentFolderId});

  final String id;
  final String name;
  final String? parentFolderId;

  factory NoteFolder.fromMap(Map<String, Object?> row) {
    return NoteFolder(
      id: row['folder_id']! as String,
      name: row['name']! as String,
      parentFolderId: row['parent_folder_id'] as String?,
    );
  }
}
