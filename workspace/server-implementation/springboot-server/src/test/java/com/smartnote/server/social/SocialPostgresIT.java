package com.smartnote.server.social;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.WebSocket;
import java.nio.charset.StandardCharsets;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Base64;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.TimeUnit;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.smartnote.server.social.SocialModels.FriendRequest;
import com.smartnote.server.social.SocialModels.Message;
import com.smartnote.server.social.SocialModels.SharedNote;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.TestPropertySource;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@TestPropertySource(properties = {
        "server.address=127.0.0.1",
        "server.port=0",
        "smartnote.auth.jwt-secret=development-only-key-do-not-use-outside-local-development"
})
class SocialPostgresIT {

    @Autowired
    private JdbcTemplate jdbc;

    @Autowired
    private SocialService social;

    @Autowired
    private ObjectMapper objectMapper;

    @LocalServerPort
    private int port;

    private long ownerId;
    private long recipientId;

    @BeforeEach
    void createAccounts() {
        String suffix = UUID.randomUUID().toString().replace("-", "");
        ownerId = createAccount("owner_" + suffix, "owner_" + suffix + "@example.test");
        recipientId = createAccount("recipient_" + suffix, "recipient_" + suffix + "@example.test");
    }

    @AfterEach
    void deleteAccounts() {
        if (ownerId > 0) {
            jdbc.update("DELETE FROM public.syncing_note WHERE user_id = ?", ownerId);
            jdbc.update("DELETE FROM public.accounts_user WHERE id = ?", ownerId);
        }
        if (recipientId > 0) {
            jdbc.update("DELETE FROM public.syncing_note WHERE user_id = ?", recipientId);
            jdbc.update("DELETE FROM public.accounts_user WHERE id = ?", recipientId);
        }
    }

    @Test
    void searchUsesExactUsernameOrEmailAndRespectsDiscoverability() {
        var matches = social.searchUsers(ownerId, recipientEmail());

        assertEquals(1, matches.size());
        assertEquals(recipientId, matches.getFirst().id());
        String email = recipientEmail();
        assertEquals(email.substring(0, email.indexOf('@')), matches.getFirst().username());

        social.updatePreferences(recipientId, false);
        assertEquals(0, social.searchUsers(ownerId, recipientEmail()).size());
        assertThrows(SocialApiException.class,
                () -> social.sendFriendRequest(ownerId, recipientId));
    }

    @Test
    void friendRequestBlockAndChatRespectRelationshipState() {
        FriendRequest request = social.sendFriendRequest(ownerId, recipientId);
        assertEquals("PENDING", request.status());
        assertThrows(SocialApiException.class,
                () -> social.sendFriendRequest(recipientId, ownerId));

        social.acceptFriendRequest(recipientId, request.requestId());
        assertEquals(1, social.friends(ownerId).size());
        var conversation = social.createConversation(ownerId, recipientId);
        UUID clientMessageId = UUID.randomUUID();
        Message first = social.sendMessage(
                ownerId, conversation.conversationId(), clientMessageId, "hello");
        Message replay = social.sendMessage(
                ownerId, conversation.conversationId(), clientMessageId, "hello");

        assertEquals(first.messageId(), replay.messageId());
        assertEquals(1, social.conversations(recipientId).getFirst().unreadCount());

        social.blockUser(recipientId, ownerId);
        assertEquals(0, social.friends(ownerId).size());
        assertThrows(SocialApiException.class,
                () -> social.sendMessage(
                        ownerId, conversation.conversationId(), UUID.randomUUID(), "blocked"));
    }

    @Test
    void shareReadsLatestOwnerRevisionAndRevocationStopsAccess() {
        FriendRequest request = social.sendFriendRequest(ownerId, recipientId);
        social.acceptFriendRequest(recipientId, request.requestId());
        UUID noteId = createNote(ownerId, "First version");
        var share = social.createShare(ownerId, noteId, recipientId);

        SharedNote firstRead = social.sharedNote(recipientId, share.shareId());
        assertEquals("First version", firstRead.contentMarkdown());
        assertFalse(firstRead.updatedSinceLastView());
        long lifetimeHours = java.time.Duration.between(
                share.createdAt(), share.expiresAt()).toHours();
        assertTrue(lifetimeHours >= 719 && lifetimeHours <= 720);

        Instant changedAt = Instant.now().plusSeconds(2).truncatedTo(ChronoUnit.MICROS);
        jdbc.update("""
                UPDATE public.syncing_note
                   SET content_markdown = ?, revision = revision + 1,
                       updated_at = ?, client_updated_at = ?
                 WHERE user_id = ? AND note_id = ?
                """, "Latest version", Timestamp.from(changedAt), Timestamp.from(changedAt),
                ownerId, noteId);
        SharedNote latestRead = social.sharedNote(recipientId, share.shareId());
        assertEquals("Latest version", latestRead.contentMarkdown());
        assertNotEquals(firstRead.revision(), latestRead.revision());
        assertEquals(changedAt, latestRead.updatedAt());
        assertTrue(latestRead.updatedSinceLastView());
        assertFalse(social.sharedNote(recipientId, share.shareId()).updatedSinceLastView());

        social.revokeShare(ownerId, share.shareId());
        assertThrows(SocialApiException.class,
                () -> social.sharedNote(recipientId, share.shareId()));
    }

    @Test
    void messageIdempotencyUnreadCursorAndHistoryPersistInPostgres() {
        FriendRequest request = social.sendFriendRequest(ownerId, recipientId);
        social.acceptFriendRequest(recipientId, request.requestId());
        var conversation = social.createConversation(ownerId, recipientId);
        UUID clientMessageId = UUID.randomUUID();

        Message sent = social.sendMessage(
                ownerId, conversation.conversationId(), clientMessageId, "persist me");
        Message repeated = social.sendMessage(
                ownerId, conversation.conversationId(), clientMessageId, "persist me");

        assertEquals(sent.messageId(), repeated.messageId());
        assertThrows(SocialApiException.class,
                () -> social.sendMessage(
                        ownerId, conversation.conversationId(), clientMessageId, "different"));
        assertEquals(1, social.messages(
                recipientId, conversation.conversationId(), 0, 50).messages().size());
        assertEquals(1, social.conversations(recipientId).getFirst().unreadCount());

        social.markRead(recipientId, conversation.conversationId(), sent.sequence());
        assertEquals(0, social.conversations(recipientId).getFirst().unreadCount());
    }

    @Test
    void httpRequiresJwtAndResolvesTheActiveAccount() throws Exception {
        HttpClient client = HttpClient.newHttpClient();
        HttpRequest authenticated = HttpRequest.newBuilder(
                        URI.create("http://127.0.0.1:" + port + "/api/v1/social/preferences/"))
                .header("Authorization", "Bearer " + token(ownerId))
                .GET()
                .build();
        HttpResponse<String> allowed = client.send(
                authenticated, HttpResponse.BodyHandlers.ofString());
        assertEquals(200, allowed.statusCode());
        assertTrue(allowed.body().contains("\"searchable\":true"));

        HttpRequest anonymous = HttpRequest.newBuilder(
                        URI.create("http://127.0.0.1:" + port + "/api/v1/social/preferences/"))
                .GET()
                .build();
        HttpResponse<String> rejected = client.send(
                anonymous, HttpResponse.BodyHandlers.ofString());
        assertEquals(401, rejected.statusCode());
    }

    @Test
    void authenticatedWebSocketReceivesCommittedMessages() throws Exception {
        FriendRequest request = social.sendFriendRequest(ownerId, recipientId);
        social.acceptFriendRequest(recipientId, request.requestId());
        var conversation = social.createConversation(ownerId, recipientId);
        CompletableFuture<String> receivedText = new CompletableFuture<>();
        WebSocket.Listener listener = new WebSocket.Listener() {
            @Override
            public void onOpen(WebSocket webSocket) {
                webSocket.request(1);
            }

            @Override
            public CompletableFuture<?> onText(
                    WebSocket webSocket,
                    CharSequence data,
                    boolean last) {
                receivedText.complete(data.toString());
                webSocket.request(1);
                return CompletableFuture.completedFuture(null);
            }

            @Override
            public void onError(WebSocket webSocket, Throwable error) {
                receivedText.completeExceptionally(error);
            }
        };
        WebSocket socket = HttpClient.newHttpClient()
                .newWebSocketBuilder()
                .header("Authorization", "Bearer " + token(recipientId))
                .buildAsync(
                        URI.create("ws://127.0.0.1:" + port + "/api/v1/social/ws/"),
                        listener)
                .get(5, TimeUnit.SECONDS);
        try {
            social.sendMessage(
                    ownerId,
                    conversation.conversationId(),
                    UUID.randomUUID(),
                    "delivered after commit");
            String event = receivedText.get(5, TimeUnit.SECONDS);
            assertTrue(event.contains("\"type\":\"message.created\""));
            assertTrue(event.contains(conversation.conversationId().toString()));
            assertTrue(event.contains("delivered after commit"));
        } finally {
            socket.sendClose(WebSocket.NORMAL_CLOSURE, "test complete")
                    .get(5, TimeUnit.SECONDS);
        }
    }

    private long createAccount(String username, String email) {
        Long id = jdbc.queryForObject("""
                INSERT INTO public.accounts_user
                    (password, is_superuser, username, first_name, last_name,
                     is_staff, is_active, date_joined, email)
                VALUES ('!', FALSE, ?, '', '', FALSE, TRUE, CURRENT_TIMESTAMP, ?)
                RETURNING id
                """, Long.class, username, email);
        if (id == null) {
            throw new IllegalStateException("Test account insert returned no id.");
        }
        return id;
    }

    private UUID createNote(long userId, String body) {
        UUID noteId = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO public.syncing_note
                    (note_id, document_id, version_id, content_format, content_markdown,
                     anchor_kind, revision, client_updated_at, created_at, updated_at,
                     user_id, title)
                VALUES (?, NULL, NULL, 'markdown', ?, '', 1, CURRENT_TIMESTAMP,
                        CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, ?, 'Shared note')
                """, noteId, body, userId);
        return noteId;
    }

    private String recipientEmail() {
        return jdbc.queryForObject(
                "SELECT email FROM public.accounts_user WHERE id = ?",
                String.class,
                recipientId);
    }

    private String token(long userId) throws Exception {
        long now = Instant.now().getEpochSecond();
        String header = encode(objectMapper.writeValueAsBytes(
                Map.of("alg", "HS256", "typ", "JWT")));
        String payload = encode(objectMapper.writeValueAsBytes(Map.of(
                "user_id", userId,
                "token_type", "access",
                "jti", UUID.randomUUID().toString(),
                "iat", now,
                "exp", now + 300)));
        String unsigned = header + "." + payload;
        Mac hmac = Mac.getInstance("HmacSHA256");
        hmac.init(new SecretKeySpec(
                "development-only-key-do-not-use-outside-local-development"
                        .getBytes(StandardCharsets.UTF_8),
                "HmacSHA256"));
        return unsigned + "." + Base64.getUrlEncoder().withoutPadding().encodeToString(
                hmac.doFinal(unsigned.getBytes(StandardCharsets.US_ASCII)));
    }

    private String encode(byte[] value) {
        return Base64.getUrlEncoder().withoutPadding().encodeToString(value);
    }
}
