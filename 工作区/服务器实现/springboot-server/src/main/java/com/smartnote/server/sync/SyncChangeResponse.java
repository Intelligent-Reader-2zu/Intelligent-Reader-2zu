package com.smartnote.server.sync;

import java.util.Map;

import com.fasterxml.jackson.annotation.JsonProperty;

public record SyncChangeResponse(
        long sequence,
        @JsonProperty("entity_type") String entityType,
        @JsonProperty("entity_id") String entityId,
        String action,
        Map<String, Object> data) {
}
