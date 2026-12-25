package com.smartnote.server.social;

import static com.smartnote.server.social.SocialModels.*;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

@Service
public class SocialService {

    private static final int MAX_HISTORY_PAGE = 100;
    private static final int MAX_CONVERSATIONS = 100;
    private static final int MAX_SHARES = 100;
    private static final int MAX_FRIEND_REQUESTS = 100;
    private static final long MAX_MESSAGE_LENGTH = 4_000;

    private final JdbcTemplate jdbc;
    private final SocialRealtimePublisher realtime;
    private final ObjectMapper objectMapper;

    public SocialService(
            JdbcTemplate jdbc,
            SocialRealtimePublisher realtime,
            ObjectMapper objectMapper) {
        this.jdbc = jdbc;
        this.realtime = realtime;
        this.objectMapper = objectMapper;
    }

    public Preferences preferences(long userId) {
        Boolean searchable = jdbc.queryForObject("""
                SELECT COALESCE(
                    (SELECT searchable FROM social.user_preferences WHERE user_id = ?),
                    TRUE)
                """, Boolean.class, userId);
        return new Preferences(Boolean.TRUE.equals(searchable));
    }

    public Preferences updatePreferences(long userId, boolean searchable) {
        jdbc.update("""
                INSERT INTO social.user_preferences (user_id, searchable, updated_at)
                VALUES (?, ?, CURRENT_TIMESTAMP)
                ON CONFLICT (user_id) DO UPDATE
                   SET searchable = EXCLUDED.searchable,
                       updated_at = CURRENT_TIMESTAMP
                """, userId, searchable);
        return new Preferences(searchable);
    }

    public List<User> searchUsers(long userId, String query) {
        String normalized = query == null ? "" : query.trim();
        if (normalized.length() < 3 || normalized.length() > 254) {
            throw SocialApiException.badRequest("搜索内容长度应为 3 到 254 个字符。");
        }
        return jdbc.query("""
                SELECT account.id, account.username
                FROM public.accounts_user AS account
                LEFT JOIN social.user_preferences AS preference
                  ON preference.user_id = account.id
                WHERE account.is_active = TRUE
                  AND COALESCE(preference.searchable, TRUE) = TRUE
                  AND account.id <> ?
                  AND (LOWER(account.username) = LOWER(?) OR LOWER(account.email) = LOWER(?))
                  AND NOT EXISTS (
                      SELECT 1 FROM social.user_blocks AS block
                      WHERE (block.blocker_id = ? AND block.blocked_id = account.id)
                         OR (block.blocker_id = account.id AND block.blocked_id = ?))
                ORDER BY LOWER(account.username), account.id
                LIMIT 20
                """,
                (rs, row) -> new User(rs.getLong("id"), rs.getString("username")),
                userId, normalized, normalized, userId, userId);
    }

    public List<Friend> friends(long userId) {
        return jdbc.query("""
                SELECT account.id AS friend_id, account.username, friendship.created_at
                FROM social.friendships AS friendship
                JOIN public.accounts_user AS account
                  ON account.id = CASE
                       WHEN friendship.user_low_id = ? THEN friendship.user_high_id
                       ELSE friendship.user_low_id
                     END
                WHERE friendship.user_low_id = ? OR friendship.user_high_id = ?
                ORDER BY LOWER(account.username), account.id
                """,
                (rs, row) -> new Friend(
                        rs.getLong("friend_id"),
                        rs.getString("username"),
                        instant(rs, "created_at")),
                userId, userId, userId);
    }

    public List<FriendRequest> friendRequests(long userId) {
        return jdbc.query("""
                SELECT request.request_id, request.from_user_id, sender.username AS from_username,
                       request.to_user_id, recipient.username AS to_username,
                       request.status, request.created_at
                FROM social.friend_requests AS request
                JOIN public.accounts_user AS sender ON sender.id = request.from_user_id
                JOIN public.accounts_user AS recipient ON recipient.id = request.to_user_id
                WHERE request.status = 'PENDING'
                  AND (request.from_user_id = ? OR request.to_user_id = ?)
                ORDER BY request.created_at DESC
                LIMIT ?
                """,
                (rs, row) -> new FriendRequest(
                        rs.getObject("request_id", UUID.class),
                        rs.getLong("from_user_id"),
                        rs.getString("from_username"),
                        rs.getLong("to_user_id"),
                        rs.getString("to_username"),
                        rs.getString("status"),
                        instant(rs, "created_at")),
                userId, userId, MAX_FRIEND_REQUESTS);
    }

    @Transactional
    public FriendRequest sendFriendRequest(long fromUserId, long toUserId) {
        if (fromUserId == toUserId) {
            throw SocialApiException.badRequest("不能向自己发送好友申请。");
        }
        if (isBlockedEitherWay(fromUserId, toUserId)) {
            throw SocialApiException.notFound("目标账号不存在或当前不可联系。");
        }
        User recipient = findDiscoverableUser(toUserId);
        if (areFriends(fromUserId, toUserId)) {
            throw SocialApiException.conflict("你们已经是好友。");
        }
        Optional<FriendRequest> pending = pendingRequest(fromUserId, toUserId);
        if (pending.isPresent()) {
            return pending.get();
        }
        if (pendingRequest(toUserId, fromUserId).isPresent()) {
            throw SocialApiException.conflict("对方已向你发送申请，请在收到的申请中处理。");
        }
        UUID requestId = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO social.friend_requests
                    (request_id, from_user_id, to_user_id, status, created_at, updated_at)
                VALUES (?, ?, ?, 'PENDING', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
                ON CONFLICT DO NOTHING
                """, requestId, fromUserId, toUserId);
        return pendingRequest(fromUserId, toUserId)
                .orElseThrow(() -> SocialApiException.conflict("好友申请状态已变化，请刷新后重试。"));
    }

    @Transactional
    public Friend acceptFriendRequest(long currentUserId, UUID requestId) {
        FriendRequest request = lockPendingRequest(currentUserId, requestId, true);
        long requesterId = request.fromUserId();
        if (isBlockedEitherWay(currentUserId, requesterId)) {
            throw SocialApiException.forbidden("屏蔽状态下不能接受好友申请。");
        }
        int updated = jdbc.update("""
                UPDATE social.friend_requests
                   SET status = 'ACCEPTED', updated_at = CURRENT_TIMESTAMP,
                       responded_at = CURRENT_TIMESTAMP
                 WHERE request_id = ? AND to_user_id = ? AND status = 'PENDING'
                """, requestId, currentUserId);
        if (updated != 1) {
            throw SocialApiException.conflict("好友申请已被处理，请刷新列表。");
        }
        createFriendship(currentUserId, requesterId);
        return findFriend(currentUserId, requesterId);
    }

    @Transactional
    public void rejectFriendRequest(long currentUserId, UUID requestId) {
        completeRequest(currentUserId, requestId, true, "REJECTED");
    }

    @Transactional
    public void cancelFriendRequest(long currentUserId, UUID requestId) {
        completeRequest(currentUserId, requestId, false, "CANCELED");
    }

    @Transactional
    public void removeFriend(long currentUserId, long friendId) {
        int deleted = jdbc.update("""
                DELETE FROM social.friendships
                 WHERE user_low_id = LEAST(?, ?) AND user_high_id = GREATEST(?, ?)
                """, currentUserId, friendId, currentUserId, friendId);
        if (deleted == 0) {
            throw SocialApiException.notFound("好友关系不存在。");
        }
    }

    public List<Block> blocks(long userId) {
        return jdbc.query("""
                SELECT block.blocked_id AS user_id, account.username, block.created_at
                FROM social.user_blocks AS block
                JOIN public.accounts_user AS account ON account.id = block.blocked_id
                WHERE block.blocker_id = ?
                ORDER BY block.created_at DESC
                """,
                (rs, row) -> new Block(
                        rs.getLong("user_id"),
                        rs.getString("username"),
                        instant(rs, "created_at")),
                userId);
    }

    @Transactional
    public void blockUser(long currentUserId, long blockedUserId) {
        if (currentUserId == blockedUserId) {
            throw SocialApiException.badRequest("不能屏蔽自己。");
        }
        requireActiveUser(blockedUserId);
        jdbc.update("""
                INSERT INTO social.user_blocks (blocker_id, blocked_id, created_at)
                VALUES (?, ?, CURRENT_TIMESTAMP)
                ON CONFLICT (blocker_id, blocked_id) DO NOTHING
                """, currentUserId, blockedUserId);
        deleteFriendshipIfExists(currentUserId, blockedUserId);
        jdbc.update("""
                UPDATE social.note_shares
                   SET revoked_at = CURRENT_TIMESTAMP
                 WHERE revoked_at IS NULL
                   AND ((owner_user_id = ? AND recipient_user_id = ?)
                     OR (owner_user_id = ? AND recipient_user_id = ?))
                """, currentUserId, blockedUserId, blockedUserId, currentUserId);
    }

    public void unblockUser(long currentUserId, long blockedUserId) {
        jdbc.update("""
                DELETE FROM social.user_blocks
                 WHERE blocker_id = ? AND blocked_id = ?
                """, currentUserId, blockedUserId);
    }

    @Transactional
    public Share createShare(long ownerUserId, UUID noteId, long recipientUserId) {
        assertFriendContactAllowed(ownerUserId, recipientUserId);
        if (!areFriends(ownerUserId, recipientUserId)) {
            throw SocialApiException.forbidden("只能向当前好友分享笔记。");
        }
        NoteRow note = findOwnedNote(ownerUserId, noteId)
                .orElseThrow(() -> SocialApiException.notFound("笔记不存在或已删除。"));
        Instant now = Instant.now();
        Instant expiresAt = now.plus(30, ChronoUnit.DAYS);
        UUID shareId = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO social.note_shares
                    (share_id, owner_user_id, recipient_user_id, note_id,
                     created_at, expires_at, revoked_at)
                VALUES (?, ?, ?, ?, ?, ?, NULL)
                """, shareId, ownerUserId, recipientUserId, noteId,
                Timestamp.from(now), Timestamp.from(expiresAt));
        return shareForOwner(ownerUserId, shareId)
                .orElseThrow(() -> new IllegalStateException("Created share could not be loaded."));
    }

    public List<Share> sentShares(long ownerUserId) {
        return shares("share.owner_user_id = ?", ownerUserId, true);
    }

    public List<Share> receivedShares(long recipientUserId) {
        return shares("""
                share.recipient_user_id = ?
                AND share.revoked_at IS NULL
                AND share.expires_at > CURRENT_TIMESTAMP
                """, recipientUserId, false);
    }

    @Transactional
    public SharedNote sharedNote(long recipientUserId, UUID shareId) {
        List<UUID> activeShares = jdbc.query("""
                SELECT share_id
                FROM social.note_shares
                WHERE share_id = ?
                  AND recipient_user_id = ?
                  AND revoked_at IS NULL
                  AND expires_at > CURRENT_TIMESTAMP
                FOR UPDATE
                """,
                (rs, row) -> rs.getObject("share_id", UUID.class),
                shareId, recipientUserId);
        if (activeShares.isEmpty()) {
            throw SocialApiException.notFound("分享不存在、已过期或已撤销。");
        }
        List<SharedNote> rows = jdbc.query("""
                SELECT share.share_id, share.owner_user_id, owner.username AS owner_username,
                       note.note_id, note.title, note.content_markdown, note.revision,
                       note.updated_at, share.expires_at
                FROM social.note_shares AS share
                JOIN public.accounts_user AS owner ON owner.id = share.owner_user_id
                JOIN public.syncing_note AS note
                  ON note.user_id = share.owner_user_id AND note.note_id = share.note_id
                WHERE share.share_id = ?
                  AND share.recipient_user_id = ?
                  AND share.revoked_at IS NULL
                  AND share.expires_at > CURRENT_TIMESTAMP
                  AND NOT EXISTS (
                      SELECT 1 FROM public.syncing_tombstone AS tombstone
                       WHERE tombstone.user_id = share.owner_user_id
                         AND tombstone.entity_type = 'note'
                         AND tombstone.entity_id = share.note_id)
                  AND NOT EXISTS (
                      SELECT 1 FROM social.user_blocks AS block
                       WHERE (block.blocker_id = share.owner_user_id
                                  AND block.blocked_id = share.recipient_user_id)
                          OR (block.blocker_id = share.recipient_user_id
                                  AND block.blocked_id = share.owner_user_id))
                """,
                (rs, row) -> new SharedNote(
                        rs.getObject("share_id", UUID.class),
                        rs.getLong("owner_user_id"),
                        rs.getString("owner_username"),
                        rs.getObject("note_id", UUID.class),
                        rs.getString("title"),
                        rs.getString("content_markdown"),
                        rs.getInt("revision"),
                        instant(rs, "updated_at"),
                        instant(rs, "expires_at"),
                        false),
                shareId, recipientUserId);
        SharedNote note = rows.stream().findFirst()
                .orElseThrow(() -> SocialApiException.notFound("分享不存在、已过期或已撤销。"));
        List<Integer> previousRevisions = jdbc.query("""
                SELECT last_viewed_revision
                FROM social.shared_note_views
                WHERE share_id = ? AND recipient_user_id = ?
                """,
                (rs, row) -> rs.getInt("last_viewed_revision"),
                shareId, recipientUserId);
        boolean updatedSinceLastView = !previousRevisions.isEmpty()
                && note.revision() > previousRevisions.getFirst();
        jdbc.update("""
                INSERT INTO social.shared_note_views
                    (share_id, recipient_user_id, last_viewed_revision, last_viewed_at)
                VALUES (?, ?, ?, CURRENT_TIMESTAMP)
                ON CONFLICT (share_id, recipient_user_id) DO UPDATE
                   SET last_viewed_revision = GREATEST(
                           shared_note_views.last_viewed_revision,
                           EXCLUDED.last_viewed_revision),
                       last_viewed_at = CURRENT_TIMESTAMP
                """, shareId, recipientUserId, note.revision());
        return new SharedNote(
                note.shareId(),
                note.ownerUserId(),
                note.ownerUsername(),
                note.noteId(),
                note.title(),
                note.contentMarkdown(),
                note.revision(),
                note.updatedAt(),
                note.expiresAt(),
                updatedSinceLastView);
    }

    @Transactional
    public void revokeShare(long ownerUserId, UUID shareId) {
        int changed = jdbc.update("""
                UPDATE social.note_shares
                   SET revoked_at = CURRENT_TIMESTAMP
                 WHERE share_id = ? AND owner_user_id = ? AND revoked_at IS NULL
                """, shareId, ownerUserId);
        if (changed == 0) {
            boolean exists = exists(
                    "SELECT EXISTS (SELECT 1 FROM social.note_shares WHERE share_id = ? AND owner_user_id = ?)",
                    shareId, ownerUserId);
            if (!exists) {
                throw SocialApiException.notFound("分享不存在。");
            }
        }
    }

    @Transactional
    public Conversation createConversation(long userId, long friendId) {
        assertFriendContactAllowed(userId, friendId);
        if (!areFriends(userId, friendId)) {
            throw SocialApiException.forbidden("只能与好友开始聊天。");
        }
        UUID conversationId = ensureConversation(userId, friendId);
        return conversation(userId, conversationId)
                .orElseThrow(() -> new IllegalStateException("Created conversation could not be loaded."));
    }

    public List<Conversation> conversations(long userId) {
        return jdbc.query("""
                SELECT conversation.conversation_id,
                       friend.id AS friend_id,
                       friend.username AS friend_username,
                       last_message.body AS last_message,
                       last_message.created_at AS last_message_at,
                       COALESCE(last_message.sequence, 0) AS last_sequence,
                       (SELECT COUNT(*)
                          FROM social.chat_messages AS unread
                          JOIN social.conversation_members AS current_member
                            ON current_member.conversation_id = conversation.conversation_id
                           AND current_member.user_id = ?
                         WHERE unread.conversation_id = conversation.conversation_id
                           AND unread.sequence > current_member.last_read_sequence
                           AND unread.sender_id <> ?) AS unread_count
                FROM social.conversation_members AS member
                JOIN social.conversations AS conversation
                  ON conversation.conversation_id = member.conversation_id
                JOIN public.accounts_user AS friend
                  ON friend.id = CASE
                       WHEN conversation.user_low_id = ? THEN conversation.user_high_id
                       ELSE conversation.user_low_id
                     END
                LEFT JOIN LATERAL (
                    SELECT message.body, message.created_at, message.sequence
                    FROM social.chat_messages AS message
                    WHERE message.conversation_id = conversation.conversation_id
                    ORDER BY message.sequence DESC
                    LIMIT 1
                ) AS last_message ON TRUE
                WHERE member.user_id = ?
                ORDER BY COALESCE(last_message.created_at, conversation.created_at) DESC
                LIMIT ?
                """,
                (rs, row) -> new Conversation(
                        rs.getObject("conversation_id", UUID.class),
                        rs.getLong("friend_id"),
                        rs.getString("friend_username"),
                        rs.getString("last_message"),
                        nullableInstant(rs, "last_message_at"),
                        rs.getLong("last_sequence"),
                        rs.getLong("unread_count")),
                userId, userId, userId, userId, MAX_CONVERSATIONS);
    }

    public MessagePage messages(long userId, UUID conversationId, long beforeSequence, int limit) {
        requireConversationMember(userId, conversationId);
        int pageSize = Math.max(1, Math.min(limit, MAX_HISTORY_PAGE));
        List<Message> descending = jdbc.query("""
                SELECT message_id, client_message_id, sequence, sender_id, body, created_at
                FROM social.chat_messages
                WHERE conversation_id = ?
                  AND (? <= 0 OR sequence < ?)
                ORDER BY sequence DESC
                LIMIT ?
                """,
                (rs, row) -> message(rs),
                conversationId, beforeSequence, beforeSequence, pageSize + 1);
        boolean hasMore = descending.size() > pageSize;
        List<Message> messages = new ArrayList<>(descending.stream()
                .limit(pageSize)
                .toList());
        messages.sort(Comparator.comparingLong(Message::sequence));
        long latestSequence = messages.isEmpty()
                ? 0
                : messages.get(messages.size() - 1).sequence();
        return new MessagePage(conversationId, List.copyOf(messages), latestSequence, hasMore);
    }

    @Transactional
    public Message sendMessage(
            long senderId,
            UUID conversationId,
            UUID clientMessageId,
            String body) {
        String normalizedBody = body == null ? "" : body;
        if (normalizedBody.isBlank() || normalizedBody.length() > MAX_MESSAGE_LENGTH) {
            throw SocialApiException.badRequest("消息不能为空且不能超过 4000 个字符。");
        }
        long recipientId = conversationFriend(senderId, conversationId);
        Optional<Message> previous = findClientMessage(senderId, clientMessageId);
        if (previous.isPresent()) {
            Message message = previous.get();
            if (!sameMessageBody(senderId, clientMessageId, conversationId, normalizedBody)) {
                throw SocialApiException.conflict("相同 client_message_id 不能用于不同消息。");
            }
            return message;
        }
        assertFriendContactAllowed(senderId, recipientId);
        if (!areFriends(senderId, recipientId)) {
            throw SocialApiException.forbidden("好友关系已失效，无法发送新消息。");
        }
        List<Message> inserted = jdbc.query("""
                INSERT INTO social.chat_messages
                    (message_id, conversation_id, sender_id, client_message_id, body)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT (sender_id, client_message_id) DO NOTHING
                RETURNING message_id, client_message_id, sequence, sender_id, body, created_at
                """,
                (rs, row) -> message(rs),
                UUID.randomUUID(), conversationId, senderId, clientMessageId, normalizedBody);
        if (inserted.isEmpty()) {
            Message duplicate = findClientMessage(senderId, clientMessageId)
                    .orElseThrow(() -> SocialApiException.conflict(
                            "消息发送状态已变化，请刷新后重试。"));
            if (!sameMessageBody(senderId, clientMessageId, conversationId, normalizedBody)) {
                throw SocialApiException.conflict("相同 client_message_id 不能用于不同消息。");
            }
            return duplicate;
        }
        Message created = inserted.getFirst();
        jdbc.update("""
                UPDATE social.conversation_members
                   SET last_read_sequence = GREATEST(last_read_sequence, ?)
                 WHERE conversation_id = ? AND user_id = ?
                """, created.sequence(), conversationId, senderId);
        publishAfterCommit(recipientId, conversationId, created);
        return created;
    }

    @Transactional
    public void markRead(long userId, UUID conversationId, long requestedSequence) {
        requireConversationMember(userId, conversationId);
        Long latest = jdbc.queryForObject("""
                SELECT COALESCE(MAX(sequence), 0)
                FROM social.chat_messages
                WHERE conversation_id = ?
                """, Long.class, conversationId);
        long bounded = Math.min(Math.max(0, requestedSequence), latest == null ? 0 : latest);
        jdbc.update("""
                UPDATE social.conversation_members
                   SET last_read_sequence = GREATEST(last_read_sequence, ?)
                 WHERE conversation_id = ? AND user_id = ?
                """, bounded, conversationId, userId);
    }

    private void completeRequest(long currentUserId, UUID requestId, boolean incoming, String status) {
        lockPendingRequest(currentUserId, requestId, incoming);
        String ownerColumn = incoming ? "to_user_id" : "from_user_id";
        int updated = jdbc.update("""
                UPDATE social.friend_requests
                   SET status = ?, updated_at = CURRENT_TIMESTAMP,
                       responded_at = CURRENT_TIMESTAMP
                 WHERE request_id = ? AND %s = ? AND status = 'PENDING'
                """.formatted(ownerColumn), status, requestId, currentUserId);
        if (updated != 1) {
            throw SocialApiException.conflict("好友申请已被处理，请刷新列表。");
        }
    }

    private FriendRequest lockPendingRequest(long currentUserId, UUID requestId, boolean incoming) {
        String ownerColumn = incoming ? "to_user_id" : "from_user_id";
        List<FriendRequest> requests = jdbc.query("""
                SELECT request.request_id, request.from_user_id, sender.username AS from_username,
                       request.to_user_id, recipient.username AS to_username,
                       request.status, request.created_at
                FROM social.friend_requests AS request
                JOIN public.accounts_user AS sender ON sender.id = request.from_user_id
                JOIN public.accounts_user AS recipient ON recipient.id = request.to_user_id
                WHERE request.request_id = ? AND request.%s = ? AND request.status = 'PENDING'
                FOR UPDATE OF request
                """.formatted(ownerColumn),
                (rs, row) -> new FriendRequest(
                        rs.getObject("request_id", UUID.class),
                        rs.getLong("from_user_id"),
                        rs.getString("from_username"),
                        rs.getLong("to_user_id"),
                        rs.getString("to_username"),
                        rs.getString("status"),
                        instant(rs, "created_at")),
                requestId, currentUserId);
        return requests.stream().findFirst()
                .orElseThrow(() -> SocialApiException.notFound("待处理的好友申请不存在。"));
    }

    private Optional<FriendRequest> pendingRequest(long fromUserId, long toUserId) {
        return jdbc.query("""
                SELECT request.request_id, request.from_user_id, sender.username AS from_username,
                       request.to_user_id, recipient.username AS to_username,
                       request.status, request.created_at
                FROM social.friend_requests AS request
                JOIN public.accounts_user AS sender ON sender.id = request.from_user_id
                JOIN public.accounts_user AS recipient ON recipient.id = request.to_user_id
                WHERE request.from_user_id = ? AND request.to_user_id = ?
                  AND request.status = 'PENDING'
                """,
                (rs, row) -> new FriendRequest(
                        rs.getObject("request_id", UUID.class),
                        rs.getLong("from_user_id"),
                        rs.getString("from_username"),
                        rs.getLong("to_user_id"),
                        rs.getString("to_username"),
                        rs.getString("status"),
                        instant(rs, "created_at")),
                fromUserId, toUserId).stream().findFirst();
    }

    private void createFriendship(long firstUserId, long secondUserId) {
        jdbc.update("""
                INSERT INTO social.friendships (user_low_id, user_high_id)
                VALUES (LEAST(?, ?), GREATEST(?, ?))
                ON CONFLICT (user_low_id, user_high_id) DO NOTHING
                """, firstUserId, secondUserId, firstUserId, secondUserId);
    }

    private Friend findFriend(long currentUserId, long friendId) {
        return jdbc.queryForObject("""
                SELECT account.id AS friend_id, account.username, friendship.created_at
                FROM social.friendships AS friendship
                JOIN public.accounts_user AS account
                  ON account.id = CASE
                       WHEN friendship.user_low_id = ? THEN friendship.user_high_id
                       ELSE friendship.user_low_id
                     END
                WHERE friendship.user_low_id = LEAST(?, ?)
                  AND friendship.user_high_id = GREATEST(?, ?)
                """,
                (rs, row) -> new Friend(
                        rs.getLong("friend_id"),
                        rs.getString("username"),
                        instant(rs, "created_at")),
                currentUserId, currentUserId, friendId, currentUserId, friendId);
    }

    private User findDiscoverableUser(long targetId) {
        List<User> users = jdbc.query("""
                SELECT account.id, account.username
                FROM public.accounts_user AS account
                LEFT JOIN social.user_preferences AS preference
                  ON preference.user_id = account.id
                WHERE account.id = ? AND account.is_active = TRUE
                  AND COALESCE(preference.searchable, TRUE) = TRUE
                """,
                (rs, row) -> new User(rs.getLong("id"), rs.getString("username")),
                targetId);
        return users.stream().findFirst()
                .orElseThrow(() -> SocialApiException.notFound("目标账号不存在或不允许被发现。"));
    }

    private void requireActiveUser(long userId) {
        Boolean active = jdbc.queryForObject("""
                SELECT EXISTS (
                    SELECT 1 FROM public.accounts_user WHERE id = ? AND is_active = TRUE)
                """, Boolean.class, userId);
        if (!Boolean.TRUE.equals(active)) {
            throw SocialApiException.notFound("目标账号不存在。");
        }
    }

    private boolean areFriends(long firstUserId, long secondUserId) {
        return exists("""
                SELECT EXISTS (
                    SELECT 1 FROM social.friendships
                    WHERE user_low_id = LEAST(?, ?) AND user_high_id = GREATEST(?, ?))
                """, firstUserId, secondUserId, firstUserId, secondUserId);
    }

    private boolean isBlockedEitherWay(long firstUserId, long secondUserId) {
        return exists("""
                SELECT EXISTS (
                    SELECT 1 FROM social.user_blocks
                    WHERE (blocker_id = ? AND blocked_id = ?)
                       OR (blocker_id = ? AND blocked_id = ?))
                """, firstUserId, secondUserId, secondUserId, firstUserId);
    }

    private void assertFriendContactAllowed(long firstUserId, long secondUserId) {
        if (firstUserId == secondUserId || isBlockedEitherWay(firstUserId, secondUserId)) {
            throw SocialApiException.notFound("目标用户不存在或当前不可联系。");
        }
    }

    private void deleteFriendshipIfExists(long firstUserId, long secondUserId) {
        jdbc.update("""
                DELETE FROM social.friendships
                 WHERE user_low_id = LEAST(?, ?) AND user_high_id = GREATEST(?, ?)
                """, firstUserId, secondUserId, firstUserId, secondUserId);
    }

    private Optional<NoteRow> findOwnedNote(long ownerUserId, UUID noteId) {
        return jdbc.query("""
                SELECT note.note_id, note.title, note.updated_at
                FROM public.syncing_note AS note
                WHERE note.user_id = ? AND note.note_id = ?
                  AND NOT EXISTS (
                      SELECT 1 FROM public.syncing_tombstone AS tombstone
                       WHERE tombstone.user_id = note.user_id
                         AND tombstone.entity_type = 'note'
                         AND tombstone.entity_id = note.note_id)
                """,
                (rs, row) -> new NoteRow(
                        rs.getObject("note_id", UUID.class),
                        rs.getString("title"),
                        instant(rs, "updated_at")),
                ownerUserId, noteId).stream().findFirst();
    }

    private Optional<Share> shareForOwner(long ownerUserId, UUID shareId) {
        return shareQuery("""
                share.owner_user_id = ? AND share.share_id = ?
                """, ownerUserId, shareId).stream().findFirst();
    }

    private List<Share> shares(String condition, Object userId, boolean sent) {
        String extra = sent ? "" : """
                  AND share.revoked_at IS NULL
                  AND share.expires_at > CURRENT_TIMESTAMP
                  AND NOT EXISTS (
                      SELECT 1 FROM social.user_blocks AS block
                       WHERE (block.blocker_id = share.owner_user_id
                                  AND block.blocked_id = share.recipient_user_id)
                          OR (block.blocker_id = share.recipient_user_id
                                  AND block.blocked_id = share.owner_user_id))
                """;
        return shareQuery(condition + extra, userId);
    }

    private List<Share> shareQuery(String condition, Object... parameters) {
        String sql = """
                SELECT share.share_id, share.owner_user_id, owner.username AS owner_username,
                       share.recipient_user_id, recipient.username AS recipient_username,
                       share.note_id, note.title AS note_title,
                       share.created_at, share.expires_at, note.updated_at AS note_updated_at,
                       (share.revoked_at IS NULL AND share.expires_at > CURRENT_TIMESTAMP
                           AND note.note_id IS NOT NULL) AS active
                FROM social.note_shares AS share
                JOIN public.accounts_user AS owner ON owner.id = share.owner_user_id
                JOIN public.accounts_user AS recipient ON recipient.id = share.recipient_user_id
                LEFT JOIN public.syncing_note AS note
                  ON note.user_id = share.owner_user_id AND note.note_id = share.note_id
                  AND NOT EXISTS (
                      SELECT 1 FROM public.syncing_tombstone AS tombstone
                       WHERE tombstone.user_id = share.owner_user_id
                         AND tombstone.entity_type = 'note'
                         AND tombstone.entity_id = share.note_id)
                WHERE %s
                ORDER BY share.created_at DESC
                LIMIT ?
                """.formatted(condition);
        Object[] args = new Object[parameters.length + 1];
        System.arraycopy(parameters, 0, args, 0, parameters.length);
        args[parameters.length] = MAX_SHARES;
        return jdbc.query(sql,
                (rs, row) -> new Share(
                        rs.getObject("share_id", UUID.class),
                        rs.getLong("owner_user_id"),
                        rs.getString("owner_username"),
                        rs.getLong("recipient_user_id"),
                        rs.getString("recipient_username"),
                        rs.getObject("note_id", UUID.class),
                        rs.getString("note_title"),
                        instant(rs, "created_at"),
                        instant(rs, "expires_at"),
                        nullableInstant(rs, "note_updated_at"),
                        rs.getBoolean("active")),
                args);
    }

    private UUID ensureConversation(long firstUserId, long secondUserId) {
        UUID candidate = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO social.conversations
                    (conversation_id, user_low_id, user_high_id)
                VALUES (?, LEAST(?, ?), GREATEST(?, ?))
                ON CONFLICT (user_low_id, user_high_id) DO NOTHING
                """, candidate, firstUserId, secondUserId, firstUserId, secondUserId);
        UUID conversationId = jdbc.queryForObject("""
                SELECT conversation_id FROM social.conversations
                 WHERE user_low_id = LEAST(?, ?) AND user_high_id = GREATEST(?, ?)
                """, UUID.class, firstUserId, secondUserId, firstUserId, secondUserId);
        if (conversationId == null) {
            throw new IllegalStateException("Conversation could not be created.");
        }
        jdbc.update("""
                INSERT INTO social.conversation_members (conversation_id, user_id)
                VALUES (?, ?), (?, ?)
                ON CONFLICT (conversation_id, user_id) DO NOTHING
                """, conversationId, firstUserId, conversationId, secondUserId);
        return conversationId;
    }

    private Optional<Conversation> conversation(long userId, UUID conversationId) {
        return conversations(userId).stream()
                .filter(value -> value.conversationId().equals(conversationId))
                .findFirst();
    }

    private long conversationFriend(long userId, UUID conversationId) {
        List<Long> users = jdbc.query("""
                SELECT CASE WHEN user_low_id = ? THEN user_high_id
                            WHEN user_high_id = ? THEN user_low_id
                            ELSE NULL END AS friend_id
                FROM social.conversations
                WHERE conversation_id = ?
                  AND (user_low_id = ? OR user_high_id = ?)
                """,
                (rs, row) -> rs.getLong("friend_id"),
                userId, userId, conversationId, userId, userId);
        return users.stream().findFirst()
                .orElseThrow(() -> SocialApiException.notFound("聊天会话不存在。"));
    }

    private void requireConversationMember(long userId, UUID conversationId) {
        if (!exists("""
                SELECT EXISTS (
                    SELECT 1 FROM social.conversation_members
                    WHERE conversation_id = ? AND user_id = ?)
                """, conversationId, userId)) {
            throw SocialApiException.notFound("聊天会话不存在。");
        }
    }

    private Optional<Message> findClientMessage(long senderId, UUID clientMessageId) {
        return jdbc.query("""
                SELECT message_id, client_message_id, sequence, sender_id, body, created_at
                FROM social.chat_messages
                WHERE sender_id = ? AND client_message_id = ?
                """,
                (rs, row) -> message(rs),
                senderId, clientMessageId).stream().findFirst();
    }

    private boolean sameMessageBody(
            long senderId,
            UUID clientMessageId,
            UUID conversationId,
            String body) {
        return exists("""
                SELECT EXISTS (
                    SELECT 1 FROM social.chat_messages
                    WHERE sender_id = ? AND client_message_id = ?
                      AND conversation_id = ? AND body = ?)
                """, senderId, clientMessageId, conversationId, body);
    }

    private void publishAfterCommit(long recipientId, UUID conversationId, Message message) {
        Runnable publish = () -> {
            try {
                String payload = objectMapper.writeValueAsString(
                        new RealtimeMessageEvent("message.created", conversationId, message));
                realtime.publish(recipientId, payload);
            } catch (Exception ignored) {
                // The persisted message remains available through history after reconnect.
            }
        };
        if (TransactionSynchronizationManager.isSynchronizationActive()) {
            TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
                @Override
                public void afterCommit() {
                    publish.run();
                }
            });
        } else {
            publish.run();
        }
    }

    private boolean exists(String sql, Object... args) {
        Boolean result = jdbc.queryForObject(sql, Boolean.class, args);
        return Boolean.TRUE.equals(result);
    }

    private Message message(ResultSet rs) throws SQLException {
        return new Message(
                rs.getObject("message_id", UUID.class),
                rs.getObject("client_message_id", UUID.class),
                rs.getLong("sequence"),
                rs.getLong("sender_id"),
                rs.getString("body"),
                instant(rs, "created_at"));
    }

    private static Instant instant(ResultSet rs, String column) throws SQLException {
        Object value = rs.getObject(column);
        if (value instanceof Timestamp timestamp) {
            return timestamp.toInstant();
        }
        if (value instanceof Instant instant) {
            return instant;
        }
        if (value instanceof java.time.OffsetDateTime dateTime) {
            return dateTime.toInstant();
        }
        return value == null ? null : java.time.OffsetDateTime.parse(value.toString()).toInstant();
    }

    private static Instant nullableInstant(ResultSet rs, String column) throws SQLException {
        return instant(rs, column);
    }

    private record NoteRow(UUID noteId, String title, Instant updatedAt) {
    }

    private record RealtimeMessageEvent(String type, UUID conversationId, Message message) {
    }
}
