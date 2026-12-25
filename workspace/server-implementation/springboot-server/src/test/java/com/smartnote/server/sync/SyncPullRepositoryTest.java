package com.smartnote.server.sync;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.mockito.ArgumentMatchers.contains;

import java.math.BigInteger;
import java.time.OffsetDateTime;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.jdbc.core.namedparam.SqlParameterSource;

class SyncPullRepositoryTest {

    private final NamedParameterJdbcTemplate jdbcTemplate =
            org.mockito.Mockito.mock(NamedParameterJdbcTemplate.class);
    private final SyncPullRepository repository = new SyncPullRepository(jdbcTemplate);

    @Test
    void advancesCursorAcrossRawEventsAndReturnsLatestEntityChangePerPage() {
        UUID noteId = UUID.fromString("5fa72e80-4a7a-4ebd-b21d-c333110c1e31");
        List<Map<String, Object>> events = List.of(
                event(1L, "note", noteId, "upsert"),
                event(2L, "note", noteId, "upsert"),
                event(3L, "progress", UUID.randomUUID(), "upsert"));
        Map<String, Object> note = new LinkedHashMap<>();
        note.put("note_id", noteId);
        note.put("title", "Reading notes");
        note.put("document_id", null);
        note.put("version_id", null);
        note.put("content_format", "markdown");
        note.put("content_markdown", "# Latest");
        note.put("anchor_kind", "page");
        note.put("anchor_start", 0L);
        note.put("anchor_end", 12L);
        note.put("anchor_page", 3);
        note.put("revision", 2);
        note.put("client_updated_at", OffsetDateTime.parse("2026-11-26T10:00:00Z"));
        note.put("updated_at", OffsetDateTime.parse("2026-11-26T10:00:01Z"));
        List<Map<String, Object>> noteRows = List.of(note);
        when(jdbcTemplate.queryForList(anyString(), any(SqlParameterSource.class)))
                .thenAnswer(invocation -> {
                    String sql = invocation.getArgument(0);
                    if (sql.contains("FROM syncing_syncchange")) {
                        return events;
                    }
                    if (sql.contains("FROM syncing_note")) {
                        return noteRows;
                    }
                    return List.of();
                });

        SyncPullResponse response = repository.pull(22L, BigInteger.ZERO, 2);

        assertEquals(BigInteger.valueOf(2), response.nextCursor());
        assertTrue(response.hasMore());
        assertEquals(1, response.changes().size());
        SyncChangeResponse change = response.changes().get(0);
        assertEquals(2L, change.sequence());
        assertEquals("note", change.entityType());
        assertEquals("upsert", change.action());
        assertEquals("Reading notes", change.data().get("title"));
        assertNull(change.data().get("document_id"));
        assertNull(change.data().get("version_id"));
        assertEquals("# Latest", change.data().get("content_markdown"));
        assertEquals(2, change.data().get("revision"));
        assertEquals(
                Map.of("kind", "page", "start", 0L, "end", 12L, "page", 3),
                change.data().get("anchor"));

        org.mockito.ArgumentCaptor<SqlParameterSource> parameters =
                org.mockito.ArgumentCaptor.forClass(SqlParameterSource.class);
        verify(jdbcTemplate).queryForList(
                contains("FROM syncing_syncchange"), parameters.capture());
        assertEquals(22L, parameters.getValue().getValue("userId"));
        assertEquals(0L, parameters.getValue().getValue("cursor"));
        assertEquals(3, parameters.getValue().getValue("pageSize"));
    }

    @Test
    void returnsHugeCursorWithoutOverflowingDatabaseSequence() {
        BigInteger cursor = BigInteger.valueOf(Long.MAX_VALUE).add(BigInteger.ONE);

        SyncPullResponse response = repository.pull(22L, cursor, 100);

        assertEquals(cursor, response.nextCursor());
        assertTrue(response.changes().isEmpty());
        assertFalse(response.hasMore());
        verify(jdbcTemplate, never()).queryForList(anyString(), any(SqlParameterSource.class));
    }

    @Test
    void projectsFolderMembershipAndFolderTombstoneAsReadOnlyChanges() {
        UUID rootId = UUID.fromString("baf0086d-f18b-4e8c-8524-09a7fda0e8a4");
        UUID childId = UUID.fromString("6c1d633e-6719-4c3b-9dc3-aac613affbc2");
        UUID deletedFolderId = UUID.fromString("f383906e-48cc-4c3c-a270-4bf9e7f89f23");
        UUID noteId = UUID.fromString("9f420011-d753-4f3d-bb55-496ab2a2d166");
        UUID deletedNoteId = UUID.fromString("50410384-259b-4431-b84e-5b51a0ba5bb4");
        List<Map<String, Object>> events = List.of(
                event(1L, "folder", rootId, "upsert"),
                event(2L, "folder", rootId, "upsert"),
                event(3L, "folder", childId, "upsert"),
                event(4L, "membership", noteId, "upsert"),
                event(5L, "folder", deletedFolderId, "delete"),
                event(6L, "membership", deletedNoteId, "delete"));
        Map<String, Object> root = new LinkedHashMap<>();
        root.put("folder_id", rootId);
        root.put("parent_folder_id", null);
        root.put("name", "Research");
        root.put("updated_at", OffsetDateTime.parse("2026-12-01T10:00:00Z"));
        Map<String, Object> child = new LinkedHashMap<>();
        child.put("folder_id", childId);
        child.put("parent_folder_id", rootId);
        child.put("name", "Drafts");
        child.put("updated_at", OffsetDateTime.parse("2026-12-01T10:01:00Z"));
        Map<String, Object> membership = new LinkedHashMap<>();
        membership.put("note_id", noteId);
        membership.put("folder_id", childId);
        membership.put("updated_at", OffsetDateTime.parse("2026-12-01T10:02:00Z"));
        Map<String, Object> folderTombstone = new LinkedHashMap<>();
        folderTombstone.put("entity_type", "folder");
        folderTombstone.put("entity_id", deletedFolderId);
        folderTombstone.put("deleted_at", OffsetDateTime.parse("2026-12-01T10:03:00Z"));
        Map<String, Object> noteTombstone = new LinkedHashMap<>();
        noteTombstone.put("entity_id", deletedNoteId);
        noteTombstone.put("deleted_at", OffsetDateTime.parse("2026-12-01T10:04:00Z"));
        when(jdbcTemplate.queryForList(anyString(), any(SqlParameterSource.class)))
                .thenAnswer(invocation -> {
                    String sql = invocation.getArgument(0);
                    SqlParameterSource parameters = invocation.getArgument(1);
                    if (sql.contains("FROM syncing_syncchange")) {
                        return events;
                    }
                    if (sql.contains("FROM syncing_folder AS folder")) {
                        return List.of(root, child);
                    }
                    if (sql.contains("FROM syncing_notefoldermembership AS membership")) {
                        return List.of(membership);
                    }
                    if (sql.contains("SELECT entity_type, entity_id, deleted_at")) {
                        return "folder".equals(parameters.getValue("entityType"))
                                ? List.of(folderTombstone)
                                : List.of();
                    }
                    if (sql.contains("SELECT entity_id, deleted_at")) {
                        return List.of(noteTombstone);
                    }
                    return List.of();
                });

        SyncPullResponse response = repository.pull(41L, BigInteger.ZERO, 10);

        assertEquals(BigInteger.valueOf(6), response.nextCursor());
        assertFalse(response.hasMore());
        assertEquals(5, response.changes().size());
        SyncChangeResponse rootChange = response.changes().get(0);
        assertEquals(2L, rootChange.sequence());
        assertEquals("folder", rootChange.entityType());
        assertEquals("Research", rootChange.data().get("name"));
        SyncChangeResponse childChange = response.changes().get(1);
        assertEquals(rootId.toString(), childChange.data().get("parent_folder_id"));
        SyncChangeResponse membershipChange = response.changes().get(2);
        assertEquals("membership", membershipChange.entityType());
        assertEquals(childId.toString(), membershipChange.data().get("folder_id"));
        SyncChangeResponse folderDelete = response.changes().get(3);
        assertEquals("delete", folderDelete.action());
        assertEquals("folder", folderDelete.data().get("entity_type"));
        SyncChangeResponse membershipDelete = response.changes().get(4);
        assertEquals("delete", membershipDelete.action());
        assertEquals("membership", membershipDelete.data().get("entity_type"));
        assertEquals(deletedNoteId.toString(), membershipDelete.data().get("entity_id"));
    }

    private static Map<String, Object> event(
            long sequence, String entityType, UUID entityId, String action) {
        return Map.of(
                "sequence", sequence,
                "entity_type", entityType,
                "entity_id", entityId,
                "action", action);
    }
}
