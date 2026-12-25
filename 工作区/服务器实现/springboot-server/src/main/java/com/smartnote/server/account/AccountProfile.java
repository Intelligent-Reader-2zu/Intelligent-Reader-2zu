package com.smartnote.server.account;

import com.fasterxml.jackson.annotation.JsonProperty;

public record AccountProfile(
        long id,
        String username,
        String email,
        @JsonProperty("date_joined") String dateJoined) {
}
