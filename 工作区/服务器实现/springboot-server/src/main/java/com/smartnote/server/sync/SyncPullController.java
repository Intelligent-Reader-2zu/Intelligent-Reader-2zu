package com.smartnote.server.sync;

import java.math.BigInteger;
import java.util.Map;

import com.smartnote.server.account.CurrentAccountRepository;
import com.smartnote.server.security.JwtUserId;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class SyncPullController {

    private static final BigInteger MIN_LIMIT = BigInteger.ONE;
    private static final BigInteger MAX_LIMIT = BigInteger.valueOf(500);

    private final CurrentAccountRepository accounts;
    private final SyncPullRepository changes;

    public SyncPullController(CurrentAccountRepository accounts, SyncPullRepository changes) {
        this.accounts = accounts;
        this.changes = changes;
    }

    @GetMapping("/api/v1/sync/pull/")
    public ResponseEntity<?> pull(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam(defaultValue = "0") String cursor,
            @RequestParam(defaultValue = "100") String limit) {
        BigInteger parsedCursor;
        BigInteger parsedLimit;
        try {
            parsedCursor = new BigInteger(cursor.trim());
            parsedLimit = new BigInteger(limit.trim());
        } catch (NumberFormatException exception) {
            return badRequest("cursor and limit must be integers.");
        }
        if (parsedCursor.signum() < 0
                || parsedLimit.compareTo(MIN_LIMIT) < 0
                || parsedLimit.compareTo(MAX_LIMIT) > 0) {
            return badRequest("cursor must be non-negative and limit must be 1..500.");
        }

        long userId = JwtUserId.require(jwt.getClaims().get("user_id"));
        if (!accounts.isActiveById(userId)) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED)
                    .body(Map.of(
                            "detail", "Given token not valid for any token type",
                            "code", "token_not_valid"));
        }
        return ResponseEntity.ok(changes.pull(userId, parsedCursor, parsedLimit.intValue()));
    }

    private static ResponseEntity<Map<String, String>> badRequest(String detail) {
        return ResponseEntity.badRequest().body(Map.of("detail", detail));
    }
}
