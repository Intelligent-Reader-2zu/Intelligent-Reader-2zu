package com.smartnote.server.account;

import java.util.Map;
import java.util.Optional;

import com.smartnote.server.security.JwtUserId;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
public class CurrentAccountController {

    private final CurrentAccountRepository accounts;

    public CurrentAccountController(CurrentAccountRepository accounts) {
        this.accounts = accounts;
    }

    @GetMapping("/api/v1/auth/me/")
    public ResponseEntity<?> currentAccount(@AuthenticationPrincipal Jwt jwt) {
        long accountId = JwtUserId.require(jwt.getClaims().get("user_id"));
        Optional<AccountProfile> account = accounts.findActiveById(accountId);
        if (account.isEmpty()) {
            return ResponseEntity.status(HttpStatus.UNAUTHORIZED)
                    .body(Map.of(
                            "detail", "Given token not valid for any token type",
                            "code", "token_not_valid"));
        }
        return ResponseEntity.ok(account.get());
    }
}
