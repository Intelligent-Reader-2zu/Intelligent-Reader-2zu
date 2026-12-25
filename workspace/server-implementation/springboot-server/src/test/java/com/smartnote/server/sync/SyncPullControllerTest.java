package com.smartnote.server.sync;

import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

import com.smartnote.server.account.CurrentAccountRepository;
import com.smartnote.server.security.SecurityConfiguration;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

@WebMvcTest(SyncPullController.class)
@Import(SecurityConfiguration.class)
class SyncPullControllerTest {

    private static final String PULL_URL = "/api/v1/sync/pull/";

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private CurrentAccountRepository accounts;

    @MockitoBean
    private SyncPullRepository changes;

    @Value("${smartnote.auth.jwt-secret}")
    private String jwtSecret;

    @Test
    void requiresBearerAccessToken() throws Exception {
        mockMvc.perform(get(PULL_URL))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.detail")
                        .value("Authentication credentials were not provided."));

        verifyNoInteractions(accounts, changes);
    }

    @Test
    void returnsDjangoCompatiblePageForTheAuthenticatedAccount() throws Exception {
        Map<String, Object> progress = Map.of(
                "document_id", "0f53fc82-a570-497a-a141-58e60974c65d",
                "version_id", "9720b088-b7aa-4dbf-9584-e0c53e8105d1",
                "position_kind", "page",
                "position_value", 12,
                "client_updated_at", "2026-11-26T10:00:00Z",
                "updated_at", "2026-11-26T10:00:01Z");
        SyncPullResponse page = new SyncPullResponse(
                List.of(new SyncChangeResponse(
                        5L,
                        "progress",
                        "5fa72e80-4a7a-4ebd-b21d-c333110c1e31",
                        "upsert",
                        progress)),
                BigInteger.valueOf(5),
                true);
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(changes.pull(7L, BigInteger.valueOf(4), 2)).thenReturn(page);
        String token = token(7L);

        mockMvc.perform(get(PULL_URL)
                        .param("cursor", "4")
                        .param("limit", "2")
                        .param("user_id", "99")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(content().json("""
                        {
                          "changes": [{
                            "sequence": 5,
                            "entity_type": "progress",
                            "entity_id": "5fa72e80-4a7a-4ebd-b21d-c333110c1e31",
                            "action": "upsert",
                            "data": {
                              "document_id": "0f53fc82-a570-497a-a141-58e60974c65d",
                              "version_id": "9720b088-b7aa-4dbf-9584-e0c53e8105d1",
                              "position_kind": "page",
                              "position_value": 12,
                              "client_updated_at": "2026-11-26T10:00:00Z",
                              "updated_at": "2026-11-26T10:00:01Z"
                            }
                          }],
                          "next_cursor": 5,
                          "has_more": true
                        }
                        """));

        verify(accounts).isActiveById(7L);
        verify(changes).pull(7L, BigInteger.valueOf(4), 2);
    }

    @Test
    void acceptsDjangoStringUserIdClaims() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(changes.pull(7L, BigInteger.ZERO, 100))
                .thenReturn(new SyncPullResponse(List.of(), BigInteger.ZERO, false));

        mockMvc.perform(get(PULL_URL)
                        .header("Authorization", "Bearer " + token("\"7\"")))
                .andExpect(status().isOk())
                .andExpect(content().json(
                        "{\"changes\":[],\"next_cursor\":0,\"has_more\":false}"));

        verify(accounts).isActiveById(7L);
        verify(changes).pull(7L, BigInteger.ZERO, 100);
    }

    @Test
    void appliesDjangoDefaultCursorAndLimit() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(true);
        when(changes.pull(7L, BigInteger.ZERO, 100))
                .thenReturn(new SyncPullResponse(List.of(), BigInteger.ZERO, false));

        mockMvc.perform(get(PULL_URL).header("Authorization", "Bearer " + token(7L)))
                .andExpect(status().isOk())
                .andExpect(content().json(
                        "{\"changes\":[],\"next_cursor\":0,\"has_more\":false}"));

        verify(changes).pull(7L, BigInteger.ZERO, 100);
    }

    @Test
    void rejectsInvalidIntegerParametersUsingDjangoErrorShape() throws Exception {
        mockMvc.perform(get(PULL_URL)
                        .param("cursor", "not-an-integer")
                        .header("Authorization", "Bearer " + token(7L)))
                .andExpect(status().isBadRequest())
                .andExpect(content().json(
                        "{\"detail\":\"cursor and limit must be integers.\"}"));

        verifyNoInteractions(accounts, changes);
    }

    @Test
    void rejectsOutOfRangeCursorAndLimit() throws Exception {
        String token = token(7L);
        mockMvc.perform(get(PULL_URL)
                        .param("cursor", "-1")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.detail")
                        .value("cursor must be non-negative and limit must be 1..500."));
        mockMvc.perform(get(PULL_URL)
                        .param("limit", "501")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.detail")
                        .value("cursor must be non-negative and limit must be 1..500."));

        verifyNoInteractions(accounts, changes);
    }

    @Test
    void rejectsInactiveAccountsBeforeReadingSyncData() throws Exception {
        when(accounts.isActiveById(7L)).thenReturn(false);

        mockMvc.perform(get(PULL_URL).header("Authorization", "Bearer " + token(7L)))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("token_not_valid"));

        verify(accounts).isActiveById(7L);
        verifyNoInteractions(changes);
    }

    @Test
    void leavesSyncPushAndNonGetPullMethodsDenied() throws Exception {
        String token = token(7L);
        mockMvc.perform(post("/api/v1/sync/push/")
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isForbidden());
        mockMvc.perform(post(PULL_URL)
                        .header("Authorization", "Bearer " + token))
                .andExpect(status().isForbidden());

        verifyNoInteractions(accounts, changes);
    }

    private String token(long userId) throws Exception {
        return token(Long.toString(userId));
    }

    private String token(String userIdJson) throws Exception {
        Instant now = Instant.now();
        String header = encode("{\"alg\":\"HS256\",\"typ\":\"JWT\"}");
        String payload = """
                {"token_type":"access","user_id":%s,"jti":"sync-pull-test","iat":%d,"exp":%d}
                """.formatted(userIdJson, now.getEpochSecond(), now.plusSeconds(300).getEpochSecond())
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
