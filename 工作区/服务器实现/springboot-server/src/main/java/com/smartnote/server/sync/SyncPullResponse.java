package com.smartnote.server.sync;

import java.math.BigInteger;
import java.util.List;

import com.fasterxml.jackson.annotation.JsonProperty;

public record SyncPullResponse(
        List<SyncChangeResponse> changes,
        @JsonProperty("next_cursor") BigInteger nextCursor,
        @JsonProperty("has_more") boolean hasMore) {
}
