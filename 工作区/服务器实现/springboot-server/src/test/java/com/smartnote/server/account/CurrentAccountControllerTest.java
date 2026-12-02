package com.smartnote.server.account;

import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Base64;
import java.util.Optional;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

import com.smartnote.server.security.SecurityConfiguration;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

@WebMvcTest(CurrentAccountController.class)
@Import(SecurityConfiguration.class)
class CurrentAccountControllerTest {

    private static final String CURRENT_ACCOUNT_URL = "/api/v1/auth/me/";

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private CurrentAccountRepository accounts;

    @Value("${smartnote.auth.jwt-secret}")
    private String jwtSecret;

    @Test
    void requiresBearerAccessToken() throws Exception {
        mockMvc.perform(get(CURRENT_ACCOUNT_URL))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.detail")
                        .value("Authentication credentials were not provided."));

        verifyNoInteractions(accounts);
    }

    @Test
    void returnsOnlyTheAccountNamedByTheVerifiedToken() throws Exception {
        AccountProfile profile = new AccountProfile(
                7L, "alice", "alice@example.com", "2026-11-26T10:00:00Z");
        when(accounts.findActiveById(7L)).thenReturn(Optional.of(profile));
        String token = token("access", 7L, Instant.now(), Instant.now().plusSeconds(300));

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .param("user_id", "99")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(content().json("""
                        {
                          "id": 7,
                          "username": "alice",
                          "email": "alice@example.com",
                          "date_joined": "2026-11-26T10:00:00Z"
                        }
                        """));

        verify(accounts).findActiveById(7L);
    }

    @Test
    void acceptsDjangoStringUserIdClaims() throws Exception {
        AccountProfile profile = new AccountProfile(
                7L, "alice", "alice@example.com", "2026-11-26T10:00:00Z");
        when(accounts.findActiveById(7L)).thenReturn(Optional.of(profile));
        String token = token("access", "\"7\"", Instant.now(), Instant.now().plusSeconds(300));

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.id").value(7));

        verify(accounts).findActiveById(7L);
    }

    @Test
    void rejectsRefreshTokensOnCurrentAccountEndpoint() throws Exception {
        String token = token("refresh", 7L, Instant.now(), Instant.now().plusSeconds(300));

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isUnauthorized());

        verifyNoInteractions(accounts);
    }

    @Test
    void rejectsExpiredAccessTokens() throws Exception {
        Instant now = Instant.now();
        String token = token("access", 7L, now.minusSeconds(120), now.minusSeconds(1));

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isUnauthorized());

        verifyNoInteractions(accounts);
    }

    @Test
    void rejectsTokensWithModifiedSignatures() throws Exception {
        String validToken = token("access", 7L, Instant.now(), Instant.now().plusSeconds(300));
        String tamperedToken = validToken.substring(0, validToken.lastIndexOf('.') + 1) + "AAAA";

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .header("Authorization", "Bearer " + tamperedToken))
                .andExpect(status().isUnauthorized());

        verifyNoInteractions(accounts);
    }

    @Test
    void rejectsNonIntegralUserIds() throws Exception {
        String token = token("access", "7.5", Instant.now(), Instant.now().plusSeconds(300));

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isUnauthorized());

        verifyNoInteractions(accounts);
    }

    @Test
    void rejectsDisabledOrMissingAccounts() throws Exception {
        when(accounts.findActiveById(7L)).thenReturn(Optional.empty());
        String token = token("access", 7L, Instant.now(), Instant.now().plusSeconds(300));

        mockMvc.perform(get(CURRENT_ACCOUNT_URL)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("token_not_valid"));

        verify(accounts).findActiveById(7L);
    }

    @Test
    void deniesUnimplementedWriteRoutesByDefault() throws Exception {
        mockMvc.perform(post("/api/v1/sync/push/"))
                .andExpect(status().isUnauthorized());

        String token = token("access", 7L, Instant.now(), Instant.now().plusSeconds(300));
        mockMvc.perform(post("/api/v1/sync/push/")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isForbidden());

        verifyNoInteractions(accounts);
    }

    private String token(String type, long userId, Instant issuedAt, Instant expiresAt)
            throws Exception {
        return token(type, Long.toString(userId), issuedAt, expiresAt);
    }

    private String token(String type, String userId, Instant issuedAt, Instant expiresAt)
            throws Exception {
        String header = encode("{\"alg\":\"HS256\",\"typ\":\"JWT\"}");
        String payload = """
                {"token_type":"%s","user_id":%s,"jti":"test-token-id","iat":%d,"exp":%d}
                """.formatted(type, userId, issuedAt.getEpochSecond(), expiresAt.getEpochSecond())
                .trim();
        String signingInput = header + "." + encode(payload);

        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(jwtSecret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        String signature = Base64.getUrlEncoder().withoutPadding()
                .encodeToString(mac.doFinal(signingInput.getBytes(StandardCharsets.US_ASCII)));
        return signingInput + "." + signature;
    }

    private String encode(String value) {
        return Base64.getUrlEncoder().withoutPadding()
                .encodeToString(value.getBytes(StandardCharsets.UTF_8));
    }
}
