package com.smartnote.server.sync;

import java.math.BigInteger;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

import org.springframework.jdbc.core.namedparam.MapSqlParameterSource;
import org.springframework.jdbc.core.namedparam.NamedParameterJdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class SyncPullRepository {

    private static final BigInteger MAX_DATABASE_SEQUENCE = BigInteger.valueOf(Long.MAX_VALUE);
    private static final DateTimeFormatter TIMESTAMP_SECONDS =
            DateTimeFormatter.ofPattern("uuuu-MM-dd'T'HH:mm:ss", Locale.ROOT);

    private static final String FIND_CHANGES = """
            SELECT sequence, entity_type, entity_id, action
            FROM syncing_syncchange
            WHERE user_id = :userId AND sequence > :cursor
            ORDER BY sequence ASC
            LIMIT :pageSize
            """;
    private static final String FIND_PROGRESS = """
            SELECT id, document_id, version_id, position_kind, position_value,
                   client_updated_at, updated_at
            FROM syncing_readingprogress
            WHERE user_id = :userId AND id IN (:ids)
            """;
    private static final String FIND_NOTES = """
            SELECT note_id, title, document_id, version_id, content_format, content_markdown,
                   anchor_kind, anchor_start, anchor_end, anchor_page, revision,
                   client_updated_at, updated_at
            FROM syncing_note
            WHERE user_id = :userId AND note_id IN (:ids)
            """;
    private static final String FIND_FOLDERS = """
            SELECT folder.folder_id, parent.folder_id AS parent_folder_id,
                   folder.name, folder.updated_at
            FROM syncing_folder AS folder
            LEFT JOIN syncing_folder AS parent
              ON parent.id = folder.parent_folder_id AND parent.user_id = folder.user_id
            WHERE folder.user_id = :userId AND folder.folder_id IN (:ids)
            """;
    private static final String FIND_MEMBERSHIPS = """
            SELECT membership.note_id, folder.folder_id, membership.updated_at
            FROM syncing_notefoldermembership AS membership
            LEFT JOIN syncing_folder AS folder
              ON folder.id = membership.folder_id AND folder.user_id = membership.user_id
            WHERE membership.user_id = :userId AND membership.note_id IN (:ids)
            """;
    private static final String FIND_TOMBSTONES = """
            SELECT entity_type, entity_id, deleted_at
            FROM syncing_tombstone
            WHERE user_id = :userId AND entity_type = :entityType
              AND entity_id IN (:ids)
            """;
    private static final String FIND_NOTE_TOMBSTONES = """
            SELECT entity_id, deleted_at
            FROM syncing_tombstone
            WHERE user_id = :userId AND entity_type = 'note'
              AND entity_id IN (:ids)
            """;

    private final NamedParameterJdbcTemplate jdbcTemplate;

    public SyncPullRepository(NamedParameterJdbcTemplate jdbcTemplate) {
        this.jdbcTemplate = jdbcTemplate;
    }

    public SyncPullResponse pull(long userId, BigInteger cursor, int limit) {
        if (cursor.compareTo(MAX_DATABASE_SEQUENCE) > 0) {
            return new SyncPullResponse(List.of(), cursor, false);
        }

        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_CHANGES,
                new MapSqlParameterSource()
                        .addValue("userId", userId)
                        .addValue("cursor", cursor.longValue())
                        .addValue("pageSize", limit + 1));
        boolean hasMore = rows.size() > limit;
        List<Event> page = rows.stream()
                .limit(limit)
                .map(SyncPullRepository::toEvent)
                .toList();
        BigInteger nextCursor = page.isEmpty()
                ? cursor
                : BigInteger.valueOf(page.get(page.size() - 1).sequence());

        Map<EntityKey, Event> latestByEntity = new LinkedHashMap<>();
        for (Event event : page) {
            latestByEntity.put(new EntityKey(event.entityType(), event.entityId()), event);
        }
        List<Event> latestEvents = latestByEntity.values().stream()
                .sorted(Comparator.comparingLong(Event::sequence))
                .toList();

        Map<EntityKey, Map<String, Object>> dataByEntity = loadPayloads(userId, latestEvents);
        List<SyncChangeResponse> changes = latestEvents.stream()
                .map(event -> new SyncChangeResponse(
                        event.sequence(),
                        event.entityType(),
                        event.entityId().toString(),
                        event.action(),
                        dataByEntity.get(new EntityKey(event.entityType(), event.entityId()))))
                .toList();
        return new SyncPullResponse(changes, nextCursor, hasMore);
    }

    private Map<EntityKey, Map<String, Object>> loadPayloads(long userId, List<Event> events) {
        Set<UUID> progressIds = new LinkedHashSet<>();
        Set<UUID> noteIds = new LinkedHashSet<>();
        Set<UUID> folderIds = new LinkedHashSet<>();
        Set<UUID> membershipIds = new LinkedHashSet<>();
        Set<UUID> noteTombstoneIds = new LinkedHashSet<>();
        Set<UUID> documentTombstoneIds = new LinkedHashSet<>();
        Set<UUID> folderTombstoneIds = new LinkedHashSet<>();
        Set<UUID> membershipTombstoneIds = new LinkedHashSet<>();

        for (Event event : events) {
            if ("delete".equals(event.action())) {
                if ("note".equals(event.entityType())) {
                    noteTombstoneIds.add(event.entityId());
                } else if ("document".equals(event.entityType())) {
                    documentTombstoneIds.add(event.entityId());
                } else if ("folder".equals(event.entityType())) {
                    folderTombstoneIds.add(event.entityId());
                } else if ("membership".equals(event.entityType())) {
                    membershipTombstoneIds.add(event.entityId());
                }
            } else if ("upsert".equals(event.action())) {
                if ("progress".equals(event.entityType())) {
                    progressIds.add(event.entityId());
                } else if ("note".equals(event.entityType())) {
                    noteIds.add(event.entityId());
                } else if ("folder".equals(event.entityType())) {
                    folderIds.add(event.entityId());
                } else if ("membership".equals(event.entityType())) {
                    membershipIds.add(event.entityId());
                }
            }
        }

        Map<EntityKey, Map<String, Object>> payloads = new LinkedHashMap<>();
        loadProgress(userId, progressIds, payloads);
        loadNotes(userId, noteIds, payloads);
        loadFolders(userId, folderIds, payloads);
        loadMemberships(userId, membershipIds, payloads);
        loadTombstones(userId, "note", noteTombstoneIds, payloads);
        loadTombstones(userId, "document", documentTombstoneIds, payloads);
        loadTombstones(userId, "folder", folderTombstoneIds, payloads);
        loadMembershipTombstones(userId, membershipTombstoneIds, payloads);
        return payloads;
    }

    private void loadProgress(
            long userId,
            Collection<UUID> ids,
            Map<EntityKey, Map<String, Object>> payloads) {
        if (ids.isEmpty()) {
            return;
        }
        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_PROGRESS, entityParameters(userId, ids));
        for (Map<String, Object> row : rows) {
            UUID id = asUuid(row.get("id"));
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("document_id", asUuid(row.get("document_id")).toString());
            data.put("version_id", asUuid(row.get("version_id")).toString());
            data.put("position_kind", row.get("position_kind"));
            data.put("position_value", ((Number) row.get("position_value")).longValue());
            data.put("client_updated_at", asDjangoTimestamp(row.get("client_updated_at")));
            data.put("updated_at", asDjangoTimestamp(row.get("updated_at")));
            payloads.put(new EntityKey("progress", id), data);
        }
    }

    private void loadNotes(
            long userId,
            Collection<UUID> ids,
            Map<EntityKey, Map<String, Object>> payloads) {
        if (ids.isEmpty()) {
            return;
        }
        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_NOTES, entityParameters(userId, ids));
        for (Map<String, Object> row : rows) {
            UUID id = asUuid(row.get("note_id"));
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("note_id", id.toString());
            data.put("title", row.get("title"));
            data.put("document_id", asNullableUuid(row.get("document_id")));
            data.put("version_id", asNullableUuid(row.get("version_id")));
            data.put("content_format", row.get("content_format"));
            data.put("content_markdown", row.get("content_markdown"));
            data.put("anchor", anchorPayload(row));
            data.put("revision", ((Number) row.get("revision")).intValue());
            data.put("client_updated_at", asDjangoTimestamp(row.get("client_updated_at")));
            data.put("updated_at", asDjangoTimestamp(row.get("updated_at")));
            payloads.put(new EntityKey("note", id), data);
        }
    }

    private void loadFolders(
            long userId,
            Collection<UUID> ids,
            Map<EntityKey, Map<String, Object>> payloads) {
        if (ids.isEmpty()) {
            return;
        }
        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_FOLDERS, entityParameters(userId, ids));
        for (Map<String, Object> row : rows) {
            UUID id = asUuid(row.get("folder_id"));
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("folder_id", id.toString());
            data.put("parent_folder_id", asNullableUuid(row.get("parent_folder_id")));
            data.put("name", row.get("name"));
            data.put("updated_at", asDjangoTimestamp(row.get("updated_at")));
            payloads.put(new EntityKey("folder", id), data);
        }
    }

    private void loadMemberships(
            long userId,
            Collection<UUID> ids,
            Map<EntityKey, Map<String, Object>> payloads) {
        if (ids.isEmpty()) {
            return;
        }
        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_MEMBERSHIPS, entityParameters(userId, ids));
        for (Map<String, Object> row : rows) {
            UUID id = asUuid(row.get("note_id"));
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("note_id", id.toString());
            data.put("folder_id", asNullableUuid(row.get("folder_id")));
            data.put("updated_at", asDjangoTimestamp(row.get("updated_at")));
            payloads.put(new EntityKey("membership", id), data);
        }
    }

    private void loadTombstones(
            long userId,
            String entityType,
            Collection<UUID> ids,
            Map<EntityKey, Map<String, Object>> payloads) {
        if (ids.isEmpty()) {
            return;
        }
        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_TOMBSTONES,
                entityParameters(userId, ids).addValue("entityType", entityType));
        for (Map<String, Object> row : rows) {
            UUID id = asUuid(row.get("entity_id"));
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("entity_type", row.get("entity_type"));
            data.put("entity_id", id.toString());
            data.put("deleted_at", asDjangoTimestamp(row.get("deleted_at")));
            payloads.put(new EntityKey(entityType, id), data);
        }
    }

    private void loadMembershipTombstones(
            long userId,
            Collection<UUID> ids,
            Map<EntityKey, Map<String, Object>> payloads) {
        if (ids.isEmpty()) {
            return;
        }
        List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                FIND_NOTE_TOMBSTONES, entityParameters(userId, ids));
        for (Map<String, Object> row : rows) {
            UUID id = asUuid(row.get("entity_id"));
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("entity_type", "membership");
            data.put("entity_id", id.toString());
            data.put("deleted_at", asDjangoTimestamp(row.get("deleted_at")));
            payloads.put(new EntityKey("membership", id), data);
        }
    }

    private static MapSqlParameterSource entityParameters(long userId, Collection<UUID> ids) {
        return new MapSqlParameterSource()
                .addValue("userId", userId)
                .addValue("ids", new ArrayList<>(ids));
    }

    private static Map<String, Object> anchorPayload(Map<String, Object> row) {
        Object kind = row.get("anchor_kind");
        if (kind == null || kind.toString().isBlank()) {
            return null;
        }
        Map<String, Object> anchor = new LinkedHashMap<>();
        anchor.put("kind", kind);
        anchor.put("start", row.get("anchor_start"));
        anchor.put("end", row.get("anchor_end"));
        if (row.get("anchor_page") != null) {
            anchor.put("page", row.get("anchor_page"));
        }
        return anchor;
    }

    private static Event toEvent(Map<String, Object> row) {
        return new Event(
                ((Number) row.get("sequence")).longValue(),
                row.get("entity_type").toString(),
                asUuid(row.get("entity_id")),
                row.get("action").toString());
    }

    private static UUID asUuid(Object value) {
        return value instanceof UUID uuid ? uuid : UUID.fromString(value.toString());
    }

    private static String asNullableUuid(Object value) {
        return value == null ? null : asUuid(value).toString();
    }

    private static String asDjangoTimestamp(Object value) {
        OffsetDateTime timestamp;
        if (value instanceof OffsetDateTime offsetDateTime) {
            timestamp = offsetDateTime;
        } else if (value instanceof Timestamp sqlTimestamp) {
            timestamp = sqlTimestamp.toInstant().atOffset(ZoneOffset.UTC);
        } else if (value instanceof Instant instant) {
            timestamp = instant.atOffset(ZoneOffset.UTC);
        } else if (value instanceof LocalDateTime localDateTime) {
            timestamp = localDateTime.atOffset(ZoneOffset.UTC);
        } else {
            timestamp = OffsetDateTime.parse(value.toString());
        }
        OffsetDateTime utc = timestamp.withOffsetSameInstant(ZoneOffset.UTC);
        String seconds = TIMESTAMP_SECONDS.format(utc);
        int micros = utc.getNano() / 1_000;
        return micros == 0
                ? seconds + "Z"
                : seconds + "." + String.format(Locale.ROOT, "%06d", micros) + "Z";
    }

    private record Event(long sequence, String entityType, UUID entityId, String action) {
    }

    private record EntityKey(String entityType, UUID entityId) {
    }
}
