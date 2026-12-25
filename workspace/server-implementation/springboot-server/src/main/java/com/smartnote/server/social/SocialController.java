package com.smartnote.server.social;

import static com.smartnote.server.social.SocialModels.*;

import java.util.List;
import java.util.Map;
import java.util.UUID;

import com.smartnote.server.account.CurrentAccountRepository;
import com.smartnote.server.security.JwtUserId;
import jakarta.validation.Valid;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class SocialController {

    private final CurrentAccountRepository accounts;
    private final SocialService social;

    public SocialController(CurrentAccountRepository accounts, SocialService social) {
        this.accounts = accounts;
        this.social = social;
    }

    @GetMapping("/api/v1/social/preferences/")
    public Preferences preferences(@AuthenticationPrincipal Jwt jwt) {
        return social.preferences(requireActiveUser(jwt));
    }

    @PutMapping("/api/v1/social/preferences/")
    public Preferences updatePreferences(
            @AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody PreferenceRequest request) {
        return social.updatePreferences(requireActiveUser(jwt), request.searchable());
    }

    @GetMapping("/api/v1/social/users/search/")
    public List<User> searchUsers(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam String query) {
        return social.searchUsers(requireActiveUser(jwt), query);
    }

    @GetMapping("/api/v1/social/friends/")
    public List<Friend> friends(@AuthenticationPrincipal Jwt jwt) {
        return social.friends(requireActiveUser(jwt));
    }

    @DeleteMapping("/api/v1/social/friends/{friendId}/")
    public ResponseEntity<Void> removeFriend(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable long friendId) {
        social.removeFriend(requireActiveUser(jwt), friendId);
        return ResponseEntity.noContent().build();
    }

    @GetMapping("/api/v1/social/friend-requests/")
    public List<FriendRequest> friendRequests(@AuthenticationPrincipal Jwt jwt) {
        return social.friendRequests(requireActiveUser(jwt));
    }

    @PostMapping("/api/v1/social/friend-requests/")
    public ResponseEntity<FriendRequest> sendFriendRequest(
            @AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody UserIdRequest request) {
        FriendRequest created = social.sendFriendRequest(
                requireActiveUser(jwt), request.userId());
        return ResponseEntity.status(HttpStatus.CREATED).body(created);
    }

    @PostMapping("/api/v1/social/friend-requests/{requestId}/accept/")
    public Friend acceptFriendRequest(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID requestId) {
        return social.acceptFriendRequest(requireActiveUser(jwt), requestId);
    }

    @PostMapping("/api/v1/social/friend-requests/{requestId}/reject/")
    public ResponseEntity<Void> rejectFriendRequest(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID requestId) {
        social.rejectFriendRequest(requireActiveUser(jwt), requestId);
        return ResponseEntity.noContent().build();
    }

    @PostMapping("/api/v1/social/friend-requests/{requestId}/cancel/")
    public ResponseEntity<Void> cancelFriendRequest(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID requestId) {
        social.cancelFriendRequest(requireActiveUser(jwt), requestId);
        return ResponseEntity.noContent().build();
    }

    @GetMapping("/api/v1/social/blocks/")
    public List<Block> blocks(@AuthenticationPrincipal Jwt jwt) {
        return social.blocks(requireActiveUser(jwt));
    }

    @PostMapping("/api/v1/social/blocks/{userId}/")
    public ResponseEntity<Void> blockUser(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable long userId) {
        social.blockUser(requireActiveUser(jwt), userId);
        return ResponseEntity.noContent().build();
    }

    @DeleteMapping("/api/v1/social/blocks/{userId}/")
    public ResponseEntity<Void> unblockUser(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable long userId) {
        social.unblockUser(requireActiveUser(jwt), userId);
        return ResponseEntity.noContent().build();
    }

    @PostMapping("/api/v1/social/shares/")
    public ResponseEntity<Share> createShare(
            @AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody ShareRequest request) {
        Share share = social.createShare(
                requireActiveUser(jwt), request.noteId(), request.recipientUserId());
        return ResponseEntity.status(HttpStatus.CREATED).body(share);
    }

    @GetMapping("/api/v1/social/shares/sent/")
    public List<Share> sentShares(@AuthenticationPrincipal Jwt jwt) {
        return social.sentShares(requireActiveUser(jwt));
    }

    @GetMapping("/api/v1/social/shares/received/")
    public List<Share> receivedShares(@AuthenticationPrincipal Jwt jwt) {
        return social.receivedShares(requireActiveUser(jwt));
    }

    @GetMapping("/api/v1/social/shares/{shareId}/note/")
    public SharedNote sharedNote(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID shareId) {
        return social.sharedNote(requireActiveUser(jwt), shareId);
    }

    @DeleteMapping("/api/v1/social/shares/{shareId}/")
    public ResponseEntity<Void> revokeShare(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID shareId) {
        social.revokeShare(requireActiveUser(jwt), shareId);
        return ResponseEntity.noContent().build();
    }

    @PostMapping("/api/v1/social/conversations/")
    public ResponseEntity<Conversation> createConversation(
            @AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody ConversationRequest request) {
        Conversation conversation = social.createConversation(
                requireActiveUser(jwt), request.friendId());
        return ResponseEntity.status(HttpStatus.CREATED).body(conversation);
    }

    @GetMapping("/api/v1/social/conversations/")
    public List<Conversation> conversations(@AuthenticationPrincipal Jwt jwt) {
        return social.conversations(requireActiveUser(jwt));
    }

    @GetMapping("/api/v1/social/conversations/{conversationId}/messages/")
    public MessagePage messages(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID conversationId,
            @RequestParam(defaultValue = "0") long beforeSequence,
            @RequestParam(defaultValue = "50") int limit) {
        return social.messages(
                requireActiveUser(jwt), conversationId, beforeSequence, limit);
    }

    @PostMapping("/api/v1/social/conversations/{conversationId}/messages/")
    public ResponseEntity<Message> sendMessage(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID conversationId,
            @Valid @RequestBody SendMessageRequest request) {
        Message message = social.sendMessage(
                requireActiveUser(jwt),
                conversationId,
                request.clientMessageId(),
                request.body());
        return ResponseEntity.status(HttpStatus.CREATED).body(message);
    }

    @PutMapping("/api/v1/social/conversations/{conversationId}/read/")
    public ResponseEntity<Void> markRead(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable UUID conversationId,
            @Valid @RequestBody ReadCursorRequest request) {
        social.markRead(
                requireActiveUser(jwt), conversationId, request.sequence());
        return ResponseEntity.noContent().build();
    }

    private long requireActiveUser(Jwt jwt) {
        long userId = JwtUserId.require(jwt.getClaims().get("user_id"));
        if (!accounts.isActiveById(userId)) {
            throw new SocialApiException(
                    HttpStatus.UNAUTHORIZED,
                    "token_not_valid",
                    "Given token not valid for any token type");
        }
        return userId;
    }
}
