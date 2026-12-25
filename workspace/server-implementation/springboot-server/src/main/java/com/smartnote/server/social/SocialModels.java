package com.smartnote.server.social;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

import com.fasterxml.jackson.databind.PropertyNamingStrategies;
import com.fasterxml.jackson.databind.annotation.JsonNaming;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Size;

public final class SocialModels {

    private SocialModels() {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record Preferences(boolean searchable) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record User(long id, String username) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record Friend(long id, String username, Instant friendsSince) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record FriendRequest(
            UUID requestId,
            long fromUserId,
            String fromUsername,
            long toUserId,
            String toUsername,
            String status,
            Instant createdAt) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record Block(long userId, String username, Instant createdAt) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record Share(
            UUID shareId,
            long ownerUserId,
            String ownerUsername,
            long recipientUserId,
            String recipientUsername,
            UUID noteId,
            String noteTitle,
            Instant createdAt,
            Instant expiresAt,
            Instant noteUpdatedAt,
            boolean active) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record SharedNote(
            UUID shareId,
            long ownerUserId,
            String ownerUsername,
            UUID noteId,
            String title,
            String contentMarkdown,
            int revision,
            Instant updatedAt,
            Instant expiresAt,
            boolean updatedSinceLastView) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record Conversation(
            UUID conversationId,
            long friendId,
            String friendUsername,
            String lastMessage,
            Instant lastMessageAt,
            long lastSequence,
            long unreadCount) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record Message(
            UUID messageId,
            UUID clientMessageId,
            long sequence,
            long senderId,
            String body,
            Instant createdAt) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record MessagePage(
            UUID conversationId,
            List<Message> messages,
            long latestSequence,
            boolean hasMore) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record UserIdRequest(@NotNull Long userId) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record PreferenceRequest(boolean searchable) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record ShareRequest(
            @NotNull UUID noteId,
            @NotNull Long recipientUserId) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record ConversationRequest(@NotNull Long friendId) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record SendMessageRequest(
            @NotNull UUID clientMessageId,
            @NotBlank @Size(max = 4000) String body) {
    }

    @JsonNaming(PropertyNamingStrategies.SnakeCaseStrategy.class)
    public record ReadCursorRequest(@NotNull Long sequence) {
    }
}
